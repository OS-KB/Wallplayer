# Mac용 Wallplayer 1.0.1

[English](README.md) · [프로젝트 소개](../README.ko.md) · [DMG 제작 스크립트](../Scripts/package.sh)

[**DMG 다운로드**](https://github.com/OS-KB/Wallplayer/raw/refs/heads/main/Distribution/Wallplayer-1.0.1-Mac.dmg) · 빌드 11 · Apple Silicon · macOS 14 이상

**macOS가 첫 실행을 차단할 수 있습니다.** 이 앱은 임시 서명했으며 Developer ID 서명과 Apple 공증을 거치지 않았습니다. 이 서명만으로는 배포자의 신원을 확인할 수 없습니다. [Apple의 공식 안내](https://support.apple.com/ko-kr/102445)를 확인하세요. 확신이 없다면 실행을 멈추고 [소스를 검토](../Sources/Wallplayer)하거나 [직접 빌드](../GUIDE.ko.md#소스에서-직접-빌드)하세요.

## 파일 확인하기

다운로드 폴더에 저장했다면 파일을 열기 전에 터미널에서 다음 명령을 실행하세요.

```sh
shasum -a 256 ~/Downloads/Wallplayer-1.0.1-Mac.dmg
```

출력된 64글자 전체를 [공개된 해시](SHA256SUMS.txt)와 비교하세요.

```text
03eff5689216474af6167f42e49e613b3469e5e124f192e6276b7330589eb714
```

다르면 파일을 열지 마세요. 해시가 같으면 이 저장소의 파일과 일치하는지 확인할 수 있습니다. 파일과 해시를 함께 바꿀 수 있는 사람이 있다면 둘 다 변조될 수 있습니다. 이것만으로 앱의 안전을 보장할 수는 없습니다.

## 확인한 범위

- 디스크 이미지가 `hdiutil verify` 검사를 통과했습니다. 읽기 전용으로 연 디스크 이미지의 앱이 배포용으로 빌드한 앱과 일치했습니다.
- [배포 전 검사 스크립트](../Scripts/verify-release.sh)로 앱과 화면 보호기의 임시 서명 무결성, 최소 OS, arm64 형식, 구성 파일과 시스템 라이브러리 경로를 확인했습니다.
- Swift 소스는 1.0.0과 같습니다. 앱과 화면 보호기 실행 파일 모두 서명 영역을 제외하면 이전 로컬 배포 빌드와 일치합니다. 버전, 저작권자 표기와 라이선스 고지를 갱신했습니다.
- M5 Mac 한 대에서 [자동화 테스트 98개와 재생 검사](../COMPATIBILITY.ko.md)를 실행했습니다. Apple 공증과 외부 보안 감사는 받지 않았습니다.

설치하기로 했다면 DMG를 열어 Wallplayer를 응용 프로그램 폴더로 옮기고 디스크 이미지를 추출하세요. [첫 배경화면 설정 방법](../GUIDE.ko.md#설치하고-첫-배경화면-적용하기)을 따라 해 보세요.
