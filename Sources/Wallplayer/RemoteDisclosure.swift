import SwiftUI

/// This sheet is rendered locally. Only an explicit link click leaves the app.
struct RemoteDisclosure: View {
    let onAgree: () -> Void
    let onCancel: () -> Void
    var accepted: Bool = false

    private var introduction: String {
        accepted
            ? L("이 Mac에서 YouTube 재생에 동의했습니다. 언제든지 동의를 철회할 수 있습니다.",
                "You enabled YouTube playback on this Mac. You can withdraw consent at any time.")
            : L("YouTube 재생은 선택 사항입니다. 동의하지 않아도 로컬 동영상과 GIF를 사용할 수 있습니다.",
                "YouTube playback is optional. You can always use local videos and GIFs.")
    }

    private var confirmation: String {
        accepted
            ? L("동의를 철회하면 YouTube 재생이 중단됩니다. 저장한 영상 주소는 보관함에 남습니다.",
                "Withdrawing consent stops YouTube playback. Saved video links stay in your library.")
            : L("‘동의하고 사용’을 누르면 위 개인정보 처리방침과 YouTube 서비스 약관에 동의하게 됩니다.",
                "By clicking “Agree and Enable,” you accept the privacy policy above and YouTube’s Terms of Service.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("YouTube 사용 안내", "YouTube and Privacy"))
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(introduction)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    detail(
                        L("재생할 때 전송되는 정보", "What YouTube receives"),
                        L("Wallplayer는 YouTube API 서비스를 이용합니다. 공식 플레이어에 영상 ID와 재생 위치, 앱 식별자를 전달합니다. Google은 IP 주소, 기기 정보와 시청 활동을 수집하고 쿠키 등을 사용할 수 있습니다. 광고가 표시될 수 있습니다.",
                          "Wallplayer uses YouTube API Services and sends the video ID, playback position, and app identifier to the official player. Google may collect your IP address, device details, and viewing activity, and may use cookies. You may see ads.")
                    )
                    detail(
                        L("이 Mac에 저장되는 정보", "What stays on this Mac"),
                        L("영상 주소와 설정, 동의 여부를 저장합니다. 재생 위치와 미리보기는 메모리에서만 처리합니다. Wallplayer는 Google 계정에 대한 접근 권한을 요청하지 않습니다.",
                          "Wallplayer saves video links, settings, and your consent choice. It keeps playback positions and previews in memory only. It never asks for access to your Google Account.")
                    )
                    detail(
                        L("연결과 삭제", "Managing your data"),
                        L("항목의 웹 권한에서 인터넷 연결을 끌 수 있습니다. 보관함에서 항목을 제거하면 저장된 주소가 삭제됩니다. Google이 보유한 정보는 Google의 정책에 따라 관리됩니다.",
                          "You can turn off internet access in each wallpaper’s web permissions. Removing a wallpaper from the library deletes its saved link. Google’s policies apply to data Google keeps.")
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 125, idealHeight: 235, maxHeight: 255)
            VStack(alignment: .leading, spacing: 8) {
                Text(confirmation)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Link(L("YouTube 서비스 약관", "YouTube Terms of Service"),
                         destination: URL(string: "https://www.youtube.com/t/terms")!)
                    Link(L("Google 개인정보처리방침", "Google Privacy Policy"),
                         destination: URL(string: L("https://policies.google.com/privacy?hl=ko",
                                                    "https://policies.google.com/privacy?hl=en"))!)
                }
            }
            HStack {
                Spacer()
                if accepted {
                    Button(L("동의 철회", "Withdraw Consent"), action: onAgree)
                        .studioAction()
                    Button(L("닫기", "Close"), action: onCancel)
                        .keyboardShortcut(.cancelAction)
                        .studioAction(primary: true)
                } else {
                    Button(L("취소", "Cancel"), action: onCancel)
                        .keyboardShortcut(.cancelAction)
                        .studioAction()
                    Button(L("동의하고 사용", "Agree and Enable"), action: onAgree)
                        .studioAction(primary: true)
                }
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 458)
        .interactiveDismissDisabled()
    }

    private func detail(_ heading: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading).font(.headline).accessibilityAddTraits(.isHeader)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
