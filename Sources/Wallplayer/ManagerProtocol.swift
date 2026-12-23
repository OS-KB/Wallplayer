import AppKit
import Combine

// Only user actions go to the engine. The menu-bar process is the single writer
// of Library.json and the sole owner of file copies, timers and desktop windows.
enum ManagerAction: Codable {
    case preferences(Preferences)
    case language(AppLanguage)
    case target(String)
    case selected(UUID?)
    case toggleFavorite(UUID)
    case collection(String, UUID)
    case rename(UUID, String)
    case togglePlaylist(UUID)
    case playlist([UUID])
    case apply(UUID, String)
    case clear(String)
    case pause, mute, next, previous, random
    case settings(PlaybackSettings, UUID, String)
    case reset(UUID, String)
    case importURLs([URL])
    case importWorkshop([URL], String?) // Selected folders only. nil skips Apply, "" targets all displays.
    case applySteamMedia(String, String) // Only a numeric ID and the original target, never a playback URL.
    case relink(UUID, URL)
    case remove(UUID)
    case onboarded, clearCache, quit
}

struct ManagerMessage: Codable {
    var serial: Int
    var action: ManagerAction
}

// Window lifecycle and transport messages must not advance action acknowledgments.
private enum ManagerSignal: String, Codable {
    case libraryOpened, libraryClosed, fullSync
}

struct ManagerSnapshot: Codable, Equatable {
    var state: LibraryState
    var displays: [DesktopDisplay]
    var target: String
    var selection: UUID?
    var status: String
    var importing: Bool
    var audioAvailable: Bool
    var recovery: Bool
    var acknowledged: Int
}

/// A patch is relative to the immediately preceding frame on this FIFO channel.
/// Always send small metadata, including nil selections, clears and no-op ACKs.
struct ManagerDelta: Codable {
    private var metadata: ManagerSnapshot
    private var count: Int
    private var edits: [Int: Wallpaper] = [:]
    private var keepPlaylist: Bool

    init?(from previous: ManagerSnapshot, to current: ManagerSnapshot) {
        let before = previous.state.items, after = current.state.items
        guard after.count >= 32, before.count == after.count else { return nil }
        for index in after.indices {
            guard before[index].id == after[index].id else { return nil }
            if before[index] != after[index] {
                edits[index] = after[index]
                if edits.count > after.count / 2 { return nil }
            }
        }
        count = after.count
        metadata = current
        metadata.state.items = []
        keepPlaylist = previous.state.playlist == current.state.playlist
        if keepPlaylist { metadata.state.playlist = [] }
    }

    func applying(to previous: ManagerSnapshot) -> ManagerSnapshot? {
        guard previous.state.items.count == count else { return nil }
        var result = metadata
        result.state.items = previous.state.items
        if keepPlaylist { result.state.playlist = previous.state.playlist }
        for (index, item) in edits {
            guard result.state.items.indices.contains(index),
                  result.state.items[index].id == item.id else { return nil }
            result.state.items[index] = item
        }
        return result
    }
}

enum ShowPanel: Codable {
    case library, firstRun, settings, files, address
    case youTube(UUID, String)
}

enum HostMessage: Codable {
    case sync(ManagerSnapshot)
    case delta(ManagerDelta)
    case show(ShowPanel)
    case poster(Data, UUID)

    static func update(_ current: ManagerSnapshot, after previous: ManagerSnapshot?) -> HostMessage {
        if let previous, let delta = ManagerDelta(from: previous, to: current) { return .delta(delta) }
        return .sync(current)
    }
}

/// Keep the authoritative stream separate from optimistic slider changes.
/// A stale ACK suppresses publication, never the patch that the next frame needs.
struct ManagerMirror {
    private(set) var baseline: ManagerSnapshot?

    mutating func receive(_ message: HostMessage, awaiting serial: Int) -> ManagerSnapshot? {
        switch message {
        case .sync(let snapshot): baseline = snapshot
        case .delta(let delta): baseline = baseline.flatMap { delta.applying(to: $0) }
        case .show, .poster: return nil
        }
        guard let baseline, baseline.acknowledged >= serial else { return nil }
        return baseline
    }
}

@MainActor
final class ManagerSession {
    private let channel: LocalChannel
    private var serial = 0
    private var pending: Task<Void, Never>?
    private var subscriber: AnyCancellable?
    private weak var model: AppModel?
    private var last: ManagerSnapshot?
    var onClosed: (() -> Void)?

    init(model: AppModel) throws {
        guard let binary = Bundle.main.executableURL else { throw CocoaError(.executableNotLoadable) }
        self.model = model
        channel = try LocalChannel.spawn(executable: binary, arguments: ["--manager"])
        channel.onClose = { [weak self] in
            ThumbnailCache.acceptsPosters = false
            ThumbnailCache.forwardPoster = nil
            self?.onClosed?()
        }
        ThumbnailCache.forwardPoster = { [weak self] image, id in
            guard let self, ThumbnailCache.acceptsPosters,
                  let frame = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let data = NSBitmapImageRep(cgImage: frame).representation(
                      using: .jpeg, properties: [.compressionFactor: 0.78]) else { return }
            self.send(.poster(data, id))
        }
        channel.onData = { [weak self] data in
            guard let self else { return }
            let decoder = JSONDecoder()
            if let message = try? decoder.decode(ManagerMessage.self, from: data) {
                guard message.serial > self.serial else { return }
                self.serial = message.serial
                self.model?.process(message.action)
                self.schedule()
            } else if let signal = try? decoder.decode(ManagerSignal.self, from: data) {
                self.handle(signal)
            }
        }
        subscriber = model.objectWillChange.sink { [weak self] in self?.schedule() }
    }

    func present(_ panel: ShowPanel) {
        sync()
        send(.show(panel))
    }

    private func handle(_ signal: ManagerSignal) {
        switch signal {
        case .libraryOpened:
            guard !ThumbnailCache.acceptsPosters else { return }
            ThumbnailCache.acceptsPosters = true
            model?.engine.capturePosters()
        case .libraryClosed:
            ThumbnailCache.acceptsPosters = false
        case .fullSync:
            last = nil
            sync()
        }
    }

    func stop() {
        pending?.cancel()
        subscriber?.cancel()
        channel.close()
    }

    private func schedule() {
        guard pending == nil else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(24)) } catch { return }
            self?.pending = nil
            self?.sync()
        }
    }

    private func sync() {
        guard let model else { return }
        let snapshot = model.snapshot(serial)
        guard last != snapshot else { return }
        if send(.update(snapshot, after: last)) { last = snapshot }
    }

    @discardableResult
    private func send(_ message: HostMessage) -> Bool {
        guard let data = try? JSONEncoder().encode(message) else { return false }
        channel.send(data)
        return true
    }
}

@MainActor
final class ManagerClient {
    private let channel: LocalChannel
    private var serial = 0
    private var mirror = ManagerMirror()
    private var requestingSync = false
    private var libraryVisible = false
    private weak var model: AppModel?
    var onShow: ((ShowPanel) -> Void)?
    var onExit: (() -> Void)?

    init(model: AppModel) throws {
        self.model = model
        channel = try LocalChannel.connect()
        channel.onData = { [weak self] data in
            guard let self else { return }
            guard let message = try? JSONDecoder().decode(HostMessage.self, from: data) else {
                self.requestSync()
                return
            }
            switch message {
            case .sync, .delta:
                if let snapshot = self.mirror.receive(message, awaiting: self.serial) {
                    self.model?.receive(snapshot)
                }
                if self.mirror.baseline == nil { self.requestSync() }
                else { self.requestingSync = false }
            case .show(let panel): self.onShow?(panel)
            case .poster(let data, let id):
                if self.libraryVisible, let image = NSImage(data: data) {
                    ThumbnailCache.storeWebSnapshot(image, for: id)
                }
            }
        }
        channel.onClose = { [weak self] in self?.onExit?() }
        model.sendAction = { [weak self] action in self?.send(action) }
    }

    func finish() { channel.finish() }

    func libraryOpened() {
        guard !libraryVisible else { return }
        libraryVisible = true
        signal(.libraryOpened)
    }

    func libraryClosed() {
        guard libraryVisible else { return }
        libraryVisible = false
        signal(.libraryClosed)
    }

    private func requestSync() {
        guard !requestingSync else { return }
        mirror = ManagerMirror()
        requestingSync = true
        signal(.fullSync)
    }

    private func signal(_ signal: ManagerSignal) {
        if let data = try? JSONEncoder().encode(signal) { channel.send(data) }
    }

    func send(_ action: ManagerAction) {
        if let data = try? JSONEncoder().encode(ManagerMessage(serial: serial + 1, action: action)) {
            serial += 1
            channel.send(data)
        }
    }
}
