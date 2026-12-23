import AVFoundation
import CoreGraphics
import Foundation

// Scripts/benchmark.sh invokes this inside a fresh work directory.
@main
enum Fixtures {
  static let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  static let width = 1920, height = 1080, frames = 180
  static let rate: Int32 = 30
  static let space = CGColorSpaceCreateDeviceRGB()
  static let bitmapInfo =
    CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

  struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
  }

  static func paint(_ ctx: CGContext, angle: Double) {
    let w = Double(width)
    let h = Double(height)
    let x = 960 + 180 * sin(angle)
    let y = 540 + 140 * cos(angle)
    let bg = CGGradient(
      colorsSpace: space,
      colors: [
        CGColor(red: 0.02, green: 0.07, blue: 0.20, alpha: 1),
        CGColor(red: 0.05, green: 0.23 + 0.11 * cos(angle), blue: 0.37, alpha: 1),
        CGColor(red: 0.25 + 0.14 * sin(angle), green: 0.08, blue: 0.46, alpha: 1),
      ] as CFArray, locations: [0, 0.53, 1])!
    ctx.drawLinearGradient(
      bg, start: CGPoint(x: 0, y: h * 0.25 + 200 * cos(angle)),
      end: CGPoint(x: w, y: h * 0.75 + 200 * sin(angle)),
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.setBlendMode(.screen)
    let colors = [
      CGColor(red: 0.10, green: 0.79, blue: 0.77, alpha: 0.95),
      CGColor(red: 0.98, green: 0.54, blue: 0.29, alpha: 0.95),
      CGColor(red: 0.63, green: 0.25, blue: 0.97, alpha: 0.95),
    ]
    for (index, color) in colors.enumerated() {
      let phase = angle + (Double(index) * 2 * .pi / 3)
      let center = CGPoint(x: x + 490 * cos(phase), y: y + 255 * sin(phase))
      let r = 157 + 33 * sin(phase)
      let radial = CGGradient(
        colorsSpace: space,
        colors: [color, color.copy(alpha: 0.45)!, color.copy(alpha: 0)!] as CFArray,
        locations: [0, 0.28, 1])!
      ctx.drawRadialGradient(
        radial, startCenter: center, startRadius: 0,
        endCenter: center, endRadius: r * 2.9, options: [])
      ctx.setLineWidth(3)
      ctx.setStrokeColor(color.copy(alpha: 0.65)!)
      ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }
    for i in 0..<96 {
      let phase = Double(i) * 2.39996322972865
      let size = 2 + Double(i % 6)
      let px = w * (0.5 + 0.46 * sin(phase + angle * Double(i % 2 + 1)))
      let py = h * (0.5 + 0.43 * cos(1.8 * phase - angle))
      ctx.setFillColor(CGColor(gray: 1, alpha: 0.45 + 0.28 * sin(phase + angle)))
      ctx.fillEllipse(in: CGRect(x: px, y: py, width: size, height: size))
    }
  }

  static func video(_ file: URL) async throws {
    let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
          AVVideoAverageBitRateKey: 6_000_000,
          AVVideoExpectedSourceFrameRateKey: Int(rate),
          AVVideoMaxKeyFrameIntervalKey: Int(rate),
          AVVideoAllowFrameReorderingKey: false,
        ],
      ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
      ])
    guard writer.canAdd(input) else { throw Failure("Cannot add H.264 video input") }
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? Failure("Cannot start writing") }
    writer.startSession(atSourceTime: .zero)
    guard let pool = adaptor.pixelBufferPool else { throw Failure("Missing pixel buffer pool") }
    for i in 0..<frames {
      let limit = Date().addingTimeInterval(12)
      while !input.isReadyForMoreMediaData {
        guard writer.status == .writing, Date() < limit else {
          throw writer.error ?? Failure("Input unavailable at frame \(i)")
        }
        try await Task.sleep(for: .milliseconds(3))
      }
      try autoreleasepool {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer
        else {
          throw Failure("Pixel buffer allocation failed")
        }
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
          throw Failure("Pixel buffer lock failed")
        }
        do {
          defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
          guard
            let ctx = CGContext(
              data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
              bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
              space: space, bitmapInfo: bitmapInfo)
          else { throw Failure("No drawing context") }
          paint(ctx, angle: 2 * .pi * Double(i) / Double(frames))
        }
        let time = CMTime(value: CMTimeValue(i), timescale: rate)
        guard adaptor.append(buffer, withPresentationTime: time) else {
          throw writer.error ?? Failure("Failed to append frame \(i)")
        }
      }
    }
    writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: rate))
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else {
      throw writer.error ?? Failure("Cannot finish writing")
    }
  }

  static func verify(_ file: URL) async throws {
    let asset = AVURLAsset(url: file)
    let duration = try await asset.load(.duration).seconds
    let audio = try await asset.loadTracks(withMediaType: .audio)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw Failure("Missing video track")
    }
    let size = try await track.load(.naturalSize)
    let fps = try await track.load(.nominalFrameRate)
    let formats = try await track.load(.formatDescriptions)
    guard let format = formats.first,
      CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264,
      size == CGSize(width: width, height: height), abs(fps - 30) < 0.01, abs(duration - 6) < 0.001,
      audio.isEmpty
    else { throw Failure("Invalid movie properties") }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)
    guard reader.startReading() else { throw Failure("Reader failed") }
    var samples = 0
    while let sample = output.copyNextSampleBuffer() {
      samples += CMSampleBufferGetNumSamples(sample)
    }
    guard reader.status == .completed, samples == frames else {
      throw Failure("Incorrect sample count")
    }
    print("\(file.path) \(samples) frames @ \(fps) fps 1920x1080 \(duration)s H.264, no audio")
  }

  static func main() async {
    do {
      let mp4 = folder.appendingPathComponent("motion.mp4")
      try await video(mp4)
      try await verify(mp4)
    } catch {
      print("Fixture generation failed: \(error)")
      exit(1)
    }
  }
}
