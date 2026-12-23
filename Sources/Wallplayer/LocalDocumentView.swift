import SwiftUI

enum AppDocument: String, Identifiable {
    case license, privacy
    var id: String { rawValue }
    var title: String {
        switch self {
        case .license: L("MIT 라이선스", "MIT License")
        case .privacy: L("개인정보 처리방침", "Privacy Policy")
        }
    }

    func load(in bundle: Bundle = .main) -> String {
        let name = self == .license ? "LICENSE" : L("PRIVACY.ko", "PRIVACY")
        let ext = self == .license ? "txt" : "md"
        guard let file = bundle.url(forResource: name, withExtension: ext),
              let text = try? String(contentsOf: file, encoding: .utf8) else {
            return L("앱에 포함된 문서를 열 수 없습니다.", "Couldn’t open the document bundled with the app.")
        }
        return text
    }
}

/// Read the same notices shipped with the source archive. Parsing is deferred
/// until the sheet opens, and only a deliberate external link opens a browser.
struct LocalDocumentView: View {
    @Environment(\.dismiss) private var dismiss
    let document: AppDocument
    @ViewState private var source = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(document.title).font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if document == .license {
                        Text(verbatim: source)
                    } else {
                        let lines = source.split(separator: "\n").map(String.init)
                        ForEach(lines.indices, id: \.self) { line(lines[$0]) }
                    }
                }
                .textSelection(.enabled)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button(L("완료", "Done")) { dismiss() }.keyboardShortcut(.cancelAction).studioAction()
            }
        }
        .padding(24).frame(width: 524, height: 420)
        .onAppear { source = document.load() }
    }

    @ViewBuilder private func line(_ value: String) -> some View {
        if value.hasPrefix("##") {
            Text(String(value.drop(while: { "# ".contains($0) }))).font(.headline).padding(.top, 5)
        } else if value.hasPrefix("|") {
            let columns = value.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            if columns.count == 2, !["---", "Data", "항목"].contains(columns[0]) {
                Text(markdown("**\(columns[0])**  \(columns[1])"))
            }
        } else if !value.hasPrefix("# "), !value.contains("](PRIVACY") {
            Text(markdown(value))
        }
    }

    private func markdown(_ line: String) -> AttributedString {
        (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(line)
    }
}
