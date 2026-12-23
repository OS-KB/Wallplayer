import Foundation
import Darwin

/// Private, length-prefixed byte stream between the desktop and manager processes.
/// There is no listener, address, temporary file, or stdout protocol.
@MainActor
final class LocalChannel {
    var onData: ((Data) -> Void)?
    var onClose: (() -> Void)?

    private var socket: ChannelSocket?
    private let process: Process?
    private var finishing = false

    static func spawn(executable: URL, arguments: [String]) throws -> LocalChannel {
        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw socketError() }
        let parent = FileHandle(fileDescriptor: pair[0], closeOnDealloc: true)
        let child = FileHandle(fileDescriptor: pair[1], closeOnDealloc: true)
        defer { try? child.close() }
        try prepare(pair[0])
        try prepare(pair[1])

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = child
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return LocalChannel(handle: parent, process: process)
    }

    static func connect() throws -> LocalChannel {
        // Refuse an accidental command-line launch with a tty, pipe or network socket.
        var type: Int32 = 0
        var length = socklen_t(MemoryLayout.size(ofValue: type))
        guard getsockopt(STDIN_FILENO, SOL_SOCKET, SO_TYPE, &type, &length) == 0,
              type == SOCK_STREAM else { throw POSIXError(.ENOTSOCK) }
        var peer = sockaddr()
        length = socklen_t(MemoryLayout.size(ofValue: peer))
        guard getpeername(STDIN_FILENO, &peer, &length) == 0,
              peer.sa_family == AF_UNIX else { throw POSIXError(.ENOTCONN) }
        try prepare(STDIN_FILENO)
        return LocalChannel(handle: FileHandle(fileDescriptor: STDIN_FILENO, closeOnDealloc: true), process: nil)
    }

    private static func socketError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    private static func prepare(_ fd: Int32) throws {
        var enabled: Int32 = 1
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) != -1,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0
        else { throw socketError() }
    }

    private init(handle: FileHandle, process: Process?) {
        self.process = process
        let socket = ChannelSocket(handle: handle)
        self.socket = socket
        socket.start { [weak self] frame in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.socket != nil else { return }
                if let frame { self.onData?(frame) } else { self.close() }
            }
        }
    }

    func send(_ data: Data) {
        guard !finishing, let socket else { return }
        guard data.count <= ChannelSocket.limit else { close(); return }
        socket.write(data)
    }

    /// Stop accepting messages, flush queued writes, then notify the caller.
    func finish() {
        guard !finishing, let socket else { return }
        finishing = true
        socket.writer.async { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.close() }
        }
    }

    /// Cancel immediately, including any blocked writer. Never wait for the child.
    func close() {
        guard let socket else { return }
        self.socket = nil
        socket.stop()
        let handler = onClose
        onData = nil
        onClose = nil
        handler?()
    }

    deinit { socket?.stop() }
}

/// Reader state belongs to one serial dispatch source. Only the writer queue
/// sends bytes. shutdown() interrupts both without closing a descriptor in use.
private final class ChannelSocket: @unchecked Sendable {
    static let limit = 64 * 1024 * 1024
    let writer = DispatchQueue(label: "Wallplayer.channel.write", qos: .userInitiated)
    private let handle: FileHandle
    private let reader: DispatchSourceRead
    private var frame = Data(count: 4)
    private var offset = 0
    private var readingLength = true

    init(handle: FileHandle) {
        self.handle = handle
        let queue = DispatchQueue(label: "Wallplayer.channel.read", qos: .userInitiated)
        reader = DispatchSource.makeReadSource(fileDescriptor: handle.fileDescriptor, queue: queue)
        // Retain the descriptor until both dispatch source cancellation and any
        // running write are complete. FileHandle owns the one and only close().
        reader.setCancelHandler { withExtendedLifetime(handle) {} }
    }

    func start(_ deliver: @escaping @Sendable (Data?) -> Void) {
        reader.setEventHandler { [weak self] in
            guard let self else { return }
            if !self.readAvailable(deliver) {
                self.reader.cancel()
                deliver(nil)
            }
        }
        reader.activate()
    }

    func stop() {
        reader.cancel()
        _ = Darwin.shutdown(handle.fileDescriptor, SHUT_RDWR)
    }

    private func readAvailable(_ deliver: (Data?) -> Void) -> Bool {
        while !reader.isCancelled {
            let count = frame.withUnsafeMutableBytes { buffer in
                Darwin.recv(handle.fileDescriptor, buffer.baseAddress!.advanced(by: offset),
                            buffer.count - offset, MSG_DONTWAIT)
            }
            if count < 0 {
                if errno == EINTR { continue }
                return errno == EAGAIN || errno == EWOULDBLOCK
            }
            guard count > 0 else { return false }
            offset += count
            guard offset == frame.count else { continue }
            offset = 0
            if readingLength {
                let length = frame.withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).bigEndian) }
                guard length <= Self.limit else { return false }
                readingLength = false
                frame = Data(count: length)
                if length > 0 { continue }
            }
            deliver(frame)
            frame = Data(count: 4)
            readingLength = true
        }
        return true
    }

    func write(_ data: Data) {
        writer.async { [weak self] in
            guard let self, !self.reader.isCancelled else { return }
            var length = UInt32(data.count).bigEndian
            guard withUnsafeBytes(of: &length, self.sendAll), data.withUnsafeBytes(self.sendAll) else {
                // The read source will observe EOF and report closure in order.
                _ = Darwin.shutdown(self.handle.fileDescriptor, SHUT_RDWR)
                return
            }
        }
    }

    private func sendAll(_ buffer: UnsafeRawBufferPointer) -> Bool {
        var offset = 0
        while offset < buffer.count {
            let count = Darwin.send(handle.fileDescriptor, buffer.baseAddress!.advanced(by: offset),
                                    buffer.count - offset, 0)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return true
    }
}
