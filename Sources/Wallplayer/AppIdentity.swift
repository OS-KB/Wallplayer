import AppKit
import SwiftUI

/// Keep the settings footer and version dialog in sync with the signed bundle.
struct AppIdentity {
    static let current = AppIdentity(info: Bundle.main.infoDictionary ?? [:])
    static let name = "Wallplayer"
    static let tagline = "Free And OpenSource"

    static let storageName = name
    static let identifier = "app.wallplayer.mac"
    static let saverIdentifier = identifier + ".saver"

    let release: String
    let copyright: String

    init(info: [String: Any]) {
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        if version.isEmpty {
            release = L("개발 빌드", "Development build")
        } else {
            release = build.isEmpty ? version : "\(version) (\(build))"
        }
        copyright = info["NSHumanReadableCopyright"] as? String ?? ""
    }
}

struct WallplayerWordmark: View {
    var compact = false

    var body: some View {
        Text(verbatim: AppIdentity.name)
            .font(.system(size: compact ? 20 : 26, weight: .bold))
            .fontWidth(.condensed)
            .tracking(compact ? -0.35 : -0.45)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }
}
