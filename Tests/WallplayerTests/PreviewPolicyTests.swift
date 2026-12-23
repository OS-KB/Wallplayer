import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Wallplayer

struct PreviewPolicyTests {
    @Test func animationPolicyIsIndependentOfDesktopSettings() {
        #expect(PreviewPolicy.delay(hardwareSupported: true) == .milliseconds(180))
        #expect(PreviewPolicy.delay(hardwareSupported: false) == .milliseconds(500))
        #expect(PreviewPolicy.powerAllowsMotion(lowPower: false, thermal: .fair))
        #expect(!PreviewPolicy.powerAllowsMotion(lowPower: true, thermal: .nominal))
        #expect(!PreviewPolicy.powerAllowsMotion(lowPower: false, thermal: .serious))
        #expect(!PreviewPolicy.powerAllowsMotion(lowPower: false, thermal: .critical))
    }

    @Test func remoteEntriesHaveDistinctOfflinePlaceholders() throws {
        let online = try #require(URL(string: "https://youtu.be/M7lc1UVf-VE"))
        let website = try #require(URL(string: "https://example.org"))
        let local = URL(fileURLWithPath: "/tmp/index.html")
        #expect(!PreviewPolicy.local(online))
        #expect(!PreviewPolicy.local(website))
        #expect(PreviewPolicy.local(local))
        let symbols = [online, website, local].map {
            PreviewPolicy.symbol(for: Wallpaper(title: "Test", kind: .web, url: $0))
        }
        #expect(Set(symbols).count == 3)
    }

    @Test func posterEdgeFitsBothLandscapeAndPortrait() {
        #expect(PreviewPolicy.largeEdge(CGSize(width: 1920, height: 1080)) == 1280)
        #expect(PreviewPolicy.largeEdge(CGSize(width: 1080, height: 1920)) == 1280)
        for height in stride(from: 1, through: 1920, by: 13) {
            let edge = PreviewPolicy.largeEdge(CGSize(width: 1920, height: height))
            let aligned = Int(ceil(Double(height * edge) / (1920 * 16))) * 16
            #expect(edge * aligned * 4 <= PreviewPolicy.largeBudget)
        }
    }

    @Test @MainActor func cachedGridPosterResizesInBothDirections() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        let item = Wallpaper(title: "Still", kind: .gif, url: file)
        defer {
            ThumbnailCache.invalidate(item.id)
            try? FileManager.default.removeItem(at: file)
        }
        let context = try #require(CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8,
                                            bytesPerRow: 1600, space: CGColorSpaceCreateDeviceGray(),
                                            bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let image = try #require(context.makeImage())
        let writer = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.gif.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        try #require(CGImageDestinationFinalize(writer))
        for edge in [448, 1280, 448] {
            let poster = await ThumbnailCache.image(for: item, large: edge == 1280)
            let frame = try #require(poster?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(frame.width == edge)
            #expect(frame.bytesPerRow * frame.height <= PreviewPolicy.largeBudget)
            let cached = await ThumbnailCache.image(for: item, large: edge == 1280)
            #expect(cached === poster)
        }
    }
}
