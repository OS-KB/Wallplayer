<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="Docs/Images/ko/aurora.jpg">
  <img width="100%" src="Docs/Images/ko/aurora.webp" alt="Mac용 Wallplayer. 보관함 창이 닫히면 지구 위로 초록빛과 붉은빛 오로라가 움직입니다.">
</picture>

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="Docs/Images/ko/desktop.jpg">
  <img width="100%" src="Docs/Images/ko/desktop.webp" alt="Mac 바탕화면 예시. 보관함을 닫아도 Finder 메뉴 막대와 Dock, 폴더와 동영상 아이콘 뒤로 오로라가 흐릅니다.">
</picture>

**Wallplayer**는 Mac에서 동영상 배경화면을 쓰고 싶을 때 Wallpaper Engine을 대신할 수 있는 무료 오픈 소스 앱입니다. 디스플레이마다 다른 동영상이나 GIF를 배경화면으로 설정하고, 동영상으로 화면 보호기도 만들 수 있습니다. 로컬 파일은 광고나 구독, 회원 가입 없이 오프라인에서 재생됩니다. 화면을 녹화하지 않고도 [창이 바탕화면을 덮으면 재생을 일시 정지합니다](Sources/Wallplayer/EnergyMonitor.swift).

**[Mac용 Wallplayer 1.0.1 다운로드](https://github.com/OS-KB/Wallplayer/releases/download/v1.0.1/Wallplayer-1.0.1-Mac.dmg)** · Apple Silicon · macOS 14 이상 · [소스에서 직접 빌드](#소스에서-직접-빌드)

<p align="center">
  <a href="README.md">English</a> · <strong>한국어</strong>　│　<a href="GUIDE.ko.md">사용 설명서</a> · <a href="PRIVACY.ko.md">개인정보 보호</a> · <a href="COMPATIBILITY.ko.md">테스트 결과</a> · <a href="LICENSE">MIT 라이선스</a>
</p>

> [!IMPORTANT]
> **처음 실행할 때** — 이 앱은 로컬에서 임시 서명했습니다. Developer ID 서명과 Apple 공증을 거치지 않아 macOS가 실행을 차단할 수 있습니다. 열기 전에 [다운로드 파일 검증 방법](Distribution/README.ko.md)과 [Apple 공식 안내](https://support.apple.com/ko-kr/102445)를 확인하세요. 출처가 의심스러우면 실행하지 마세요.

[**브라우저에서 체험하기**](https://os-kb.github.io/Wallplayer/#try) · [바탕화면 영상 보기](Docs/Images/en/desktop.mp4)

모의 Mac 바탕화면에서 Dock의 Wallplayer 아이콘을 클릭해 보세요. 설치 없이 실제 앱의 보관함과 설정 화면을 살펴볼 수 있습니다. Mac 설정은 바뀌지 않습니다. 오프라인에서는 [프로젝트 ZIP](https://github.com/OS-KB/Wallplayer/archive/refs/heads/main.zip)을 풀고 `Docs/index.html`을 여세요.

## 표지 속 배경화면 사용하기

1. DMG를 열어 **Wallplayer**를 **응용 프로그램** 폴더로 옮기고 실행하세요. **Settings → General → App language**에서 한국어를 고를 수 있습니다.
2. [오로라 · 10초 · 1080p MP4](https://github.com/OS-KB/Wallplayer/raw/refs/heads/main/Examples/Aurora.mp4)를 저장하거나 원하는 동영상이나 GIF를 준비해 보관함으로 끌어오세요.
3. 디스플레이를 선택하고 **적용**을 누르세요. 보관함을 닫은 뒤 **Option 키를 누른 채 메뉴 막대 아이콘을 클릭**하면 일시 정지하거나 다시 재생합니다.

**기본 배경화면 사용**을 선택하거나 앱을 종료하면 원래 배경화면이 보입니다. 기본 설정에서는 원본 파일을 그 자리에서 읽으므로 먼저 오래 보관할 폴더에 저장하세요.

<details>
<summary><strong>Wallpaper Engine이 있어야 하나요?</strong></summary>

내 동영상이나 GIF를 쓸 때는 Wallpaper Engine을 구매하거나 Steam에 로그인할 필요가 없습니다. [Steam 창작마당](GUIDE.ko.md#steam-창작마당-링크로-가져오기)에서 직접 내려받을 때만 Wallpaper Engine을 보유한 Steam 계정이 필요합니다. 지원 형식은 동영상, GIF, 웹 프로젝트입니다. 장면(Scene), 실행 앱, `.pkg` 파일은 지원하지 않습니다.

</details>

<details>
<summary><strong>YouTube 링크로 해 보기</strong> · Walliverse의 Cat in the Swamp</summary>

[Cat in the Swamp](https://www.youtube.com/watch?v=ZXHY-EnWPGw)의 링크를 복사하세요. **+ → 웹 주소 추가…**에 붙여 넣고 적용한 뒤 YouTube 이용 안내를 확인하세요. 바탕화면이 절반 넘게 보여야 재생을 시작할 수 있습니다.

영상 제작자가 외부 재생을 허용한 경우에 YouTube 공식 플레이어로 스트리밍합니다. 영상의 권리는 원작자에게 있으며 원본 파일은 배포본에 포함하지 않았습니다.

</details>

## 자주 쓰는 앱과 함께

| 이런 상황에서 | Wallplayer는 이렇게 동작합니다 |
| --- | --- |
| **Safari**나 **Chrome**을 전체 화면으로 볼 때 | 기본 설정에서는 가려진 디스플레이의 배경화면을 일시 정지합니다. 로컬 영상은 마지막 프레임을 유지할 수 있습니다. |
| **Spotify**로 음악을 들을 때 | 배경음이 켜져 있다면 **설정 → 사운드 → 다른 앱이 소리를 재생할 때**로 자동 음소거할 수 있습니다. 새 보관함은 처음부터 음소거 상태입니다. |
| **Canva**나 **Notion**으로 작업할 때 | **설정 → 재생 → 앱 추가…**에서 설치된 Mac 앱을 선택하세요. 해당 앱이 실행 중이면 최소화해도 배경화면이 멈춥니다. 브라우저 탭을 여는 것만으로는 이 규칙이 적용되지 않습니다. |

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/ko/inspector.png">
  <img width="100%" src="Docs/Images/ko/inspector-light.png" alt="디스플레이, 속도, 프레임 제한, 음량과 반복 구간을 조절하고 화면 보호기를 만드는 상세 설정입니다.">
</picture>

좋아하는 장면만 반복하거나 다른 모니터에 맞춰 구도를 바꿔 보세요. 로컬 영상으로 [소리 없는 화면 보호기](GUIDE.ko.md#잠금-화면과-사운드)도 만들 수 있습니다. 화면 보호기 파일에는 영상 사본이 들어갑니다.

## Wallplayer는 무엇을 확인하나요?

로컬 동영상과 GIF는 오프라인에서 재생됩니다. Wallplayer는 가입이 필요 없고 사용 통계를 수집하지 않습니다. 개발자가 운영하는 서버가 없으며 손쉬운 사용 권한도 꺼 둘 수 있습니다.

| 질문 | Mac에서 하는 일 | 코드로 확인하기 |
| --- | --- | --- |
| 바탕화면이 가려진 걸 어떻게 아나요? | 창의 위치, 크기, 레이어와 불투명도를 확인합니다. 화면을 녹화하지 않습니다. | [창 가림 감지](Sources/Wallplayer/EnergyMonitor.swift) · [테스트](Tests/WallplayerTests/CoverageTests.swift) |
| 음악을 듣거나 녹음하나요? | Core Audio로 어떤 프로세스가 소리를 출력 중인지 확인합니다. 마이크나 실제 음성 데이터는 사용하지 않습니다. | [오디오 감지](Sources/Wallplayer/OtherAudioMonitor.swift) |
| 어떤 정보가 남나요? | 경로, 주소, 설정과 디스플레이 선택을 Mac에 평문으로 저장합니다. 비밀 키나 토큰이 든 주소는 피하세요. | [보관함 저장](Sources/Wallplayer/LibraryState.swift) |
| 언제 인터넷에 연결되나요? | 일반 웹 배경화면은 기본적으로 인터넷에 연결되며 스크립트를 실행할 수 있습니다. Wallplayer는 전용 YouTube 플레이어를 불러오기 전에 동의를 구합니다. YouTube에서 광고를 표시할 수 있습니다. 창작마당 다운로드는 Steam에 연결됩니다. | [웹 권한](Sources/Wallplayer/WebSurface.swift) · [동의 화면](Sources/Wallplayer/RemoteDisclosure.swift) · [Steam 설치](Sources/Wallplayer/SteamInstall.swift) |

[앱별 일시 정지 예시](Docs/Images/ko/playback.png) · [개인정보 보호 화면](Docs/Images/ko/privacy.png) · [개인정보 처리방침 전문](PRIVACY.ko.md)

## 소스에서 직접 빌드

[Swift 패키지](Package.swift)는 Apple 프레임워크로 구성되어 외부 패키지를 설치할 필요가 없습니다. Apple Silicon Mac에 macOS 26 이상 SDK가 포함된 Apple 개발 도구를 설치하고 프로젝트 폴더에서 실행하세요.

```sh
swift test
./Scripts/build.sh
./Scripts/verify-release.sh dist/Wallplayer.app
```

앱은 `dist/Wallplayer.app`에 생성됩니다. 터미널에서 `./Scripts/benchmark.sh`를 실행하면 실제 바탕화면을 바꾸지 않고 반복 재생과 일시 정지를 검사합니다.

**1.0.1(빌드 11)**은 M5 Mac 한 대에서 19개 모음의 테스트 98개를 통과했습니다. [검사 결과](COMPATIBILITY.ko.md)에 재생 실험, 기기 범위와 추가로 확인할 부분을 정리했습니다. 자체 검사이며 외부 보안 감사는 받지 않았습니다.

## 오픈 소스

[MIT 라이선스](LICENSE)에 따라 자유롭게 사용하고 코드를 읽거나 수정하고, 재배포하거나 판매할 수 있습니다. 사본이나 상당 부분을 배포할 때 저작권 및 라이선스 고지를 유지해 주세요. 외부 영상과 앱 이름, 서비스에는 각 권리자의 조건이 적용됩니다.

[재생 엔진 읽기](Sources/Wallplayer/PlaybackEngine.swift) · [테스트 살펴보기](Tests/WallplayerTests) · [버그 제보](https://github.com/OS-KB/Wallplayer/issues)

[예시 영상 출처와 이용 조건](Examples/README.md)

[오로라 원본 영상](https://science.nasa.gov/svs/iss-views-aurora-from-the-november-11-13-2025-geomagnetic-storm/)은 NASA 존슨 우주 센터의 지구과학·원격탐사 부서에서 제공했습니다. 표지에는 일부 장면을 잘라 색감을 조정한 영상을 사용했습니다.
