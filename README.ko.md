<div align="center">

<img src="docs/images/app-icon.png" width="112" height="112" alt="MouseLock 아이콘" />

# MouseLock

**macOS 창 모드 게임 커서 가두기 & Windows식 마우스 감도 보정 유틸리티**

[English](README.md) · **한국어**

[![Release](https://img.shields.io/github/v/release/sjinie/mouseLock?style=flat-square&color=38bdf8)](https://github.com/sjinie/mouseLock/releases/latest)
![Platform](https://img.shields.io/badge/macOS-13%2B%20%2F%2026%2B%20(Apple%20Silicon)-1e293b?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-5%20%C2%B7%20Zero%20Dependencies-f05138?style=flat-square)
![Polling](https://img.shields.io/badge/Polling%20Rate-125Hz%20%E2%80%93%208000Hz-0ea5e9?style=flat-square)

[최신 DMG 다운로드](https://github.com/sjinie/mouseLock/releases/latest) · [변경 이력](CHANGELOG.md) · [코드 서명 및 릴리스 가이드](docs/RELEASE.md)

</div>

---

**macOS 26+**에서 **리그 오브 레전드(League of Legends)** 같은 게임을 창 모드로 돌리다 보면, 한타 중에 커서가 창 밖으로 빠져나가 바탕화면을 클릭하고 포커스를 뺏기는 일이 꽤 자주 생깁니다. 게다가 macOS 기본 포인터 감도와 가속은 Windows에서 쓰던 손맛과 달라 적응이 쉽지 않습니다.

MouseLock은 마우스 자체 DPI나 macOS 시스템 포인터 설정을 건드리지 않고 이 두 가지를 해결합니다. 메뉴 막대에 조용히 상주하면서 커서를 게임 창 안에 잡아두고, `⌘Tab`으로 룬이나 공략을 찾아볼 때는 알아서 잠금을 잠시 풀었다가 돌아오면 바로 다시 잠급니다. 1000Hz~8000Hz 고폴링 게이밍 마우스에서도 테두리에서 커서가 튀지 않도록 설계했습니다.

## 스크린샷

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/screenshot-sensitivity.png" alt="감도 & 가속 탭" /><br />
      <sub><b>감도 & 가속</b> — DPI 비율 보정, Windows 1~11단계, Windows 11 가속 근사</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/screenshot-confinement.png" alt="커서 가두기 탭" /><br />
      <sub><b>커서 가두기</b> — 가장자리 여백, 창 전환 자동 일시 정지, 임시 해제 키, 갱신 한도</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/screenshot-profiles.png" alt="게임 프로필 탭" /><br />
      <sub><b>게임 프로필</b> — League of Legends GameClient 기본 프리셋 및 앱 추가</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/screenshot-diagnostics.png" alt="일반 & 진단 탭" /><br />
      <sub><b>일반 & 진단</b> — 로그인 시 실행, 손쉬운 사용 상태, 코드 서명 및 실시간 폴링레이트</sub>
    </td>
  </tr>
</table>

## 해결하는 문제

### 1. 게임 중 `⌘Tab`으로 룬·웹서핑해도 다시 잠글 필요 없음
잠깐 브라우저로 OP.GG를 보거나 Discord를 확인할 때마다 잠금이 완전히 풀려버리면 매번 단축키를 다시 눌러야 해서 번거롭습니다. MouseLock은 다른 앱으로 전환하거나 Spotlight·Mission Control·다른 Space를 열거나 창을 최소화하면 세션을 유지한 채 **일시 정지**로 전환해 커서를 즉시 풀어줍니다. 게임 창으로 돌아오면 별도 조작 없이 자동으로 다시 잠깁니다.

게임에서 나가지 않고 바깥 창만 잠깐 클릭하고 싶다면 **오른쪽 Option**(설정에서 `Fn` 또는 `⌃⌥`로 변경 가능)을 누르고 있는 동안만 커서를 풀 수 있습니다. 키에서 손을 떼면 현재 화면을 다시 확인한 뒤 바로 재잠금됩니다.

### 2. 1000Hz~8000Hz 고폴링 마우스 테두리 튐 해결
메인 스레드에서 이벤트마다 `CGWarpMouseCursorPosition`을 호출하면 1000Hz 이상 마우스에서 WindowServer 호출이 밀리고 대기 중인 HID 패킷과 엇갈리면서 커서가 테두리에서 튀게 됩니다.

MouseLock은 `CGEventTap`을 `.userInteractive` 전용 스레드로 분리하고 콜백 안에서 AppKit이나 창 목록 조회 IPC를 호출하지 않습니다. 기본 **커서 분리 (권장)** 모드에서는 `CGAssociateMouseAndMouseCursorPosition(false)`로 OS의 커서 이탈을 막고, 입력 계산은 마우스 폴링레이트 그대로 처리하면서 화면 커서 갱신만 120 / 240 / 360 Hz 한도로 병합합니다(클릭·스크롤 직전에는 즉시 반영). 환경에 따라 **커서 연결 (호환 모드)**로도 전환할 수 있습니다.

### 3. macOS에서 Windows와 같은 마우스 감도 (CursorSense 스타일)
현재 마우스 DPI, Windows에서 쓰던 DPI, Windows 제어판 속도 단계(`1/11`~`11/11`)를 그대로 입력하면 됩니다. **포인터 정확도 향상**을 켜면 Windows 11 5점 곡선(`SmoothMouseXCurve` / `SmoothMouseYCurve`)과 Windows 디스플레이 배율 보정이 함께 적용됩니다.

고폴링 마우스에서 패킷당 이동량이 작아 가속이 덜 걸리는 문제를 막기 위해 `CGEventTimestamp` 기반 패킷 간격(`dt`, 8ms EMA)을 125Hz 기준 속도로 정규화해 계산합니다. 다른 앱으로 전환해 일시 정지된 동안 감도 보정을 끌지, 전역으로 유지할지도 선택할 수 있습니다.

### 4. 실전 macOS 게임 환경에 맞춘 디테일
- **리그 오브 레전드 기본 프로필**: `com.riotgames.LeagueofLegends.GameClient`(최소 `640×480 pt`)만 인식하도록 기본 등록되어 있어 Riot Client나 로비 창에서는 커서를 잡지 않고 실제 게임 화면이 뜰 때만 자동 잠금됩니다.
- **창 가장자리 여백 프리셋**: `없음(0 pt)`, `테두리 없음(1 pt)`, `작게(2 pt)`, `제목 막대 포함(위 28 pt)`, `사용자 지정`을 지원해 LoL 화면 끝 카메라 이동(엣지 패닝)은 유지하면서 macOS 창 크기 조절 테두리에 걸리지 않게 합니다.
- **조용한 메뉴 막대 앱**: 기본적으로 `.accessory` 정책으로 동작해 게임 중 Dock이나 `⌘Tab` 목록에 끼어들지 않습니다.

## 빠른 시작

1. **설치**: [GitHub Releases](https://github.com/sjinie/mouseLock/releases/latest)에서 `MouseLock-2.0.0-arm64.dmg`를 받아 `MouseLock.app`을 **응용 프로그램(Applications)** 폴더로 옮깁니다.
   > **Gatekeeper 안내**: 현재 배포 DMG는 유료 Apple Developer ID 대신 로컬 X.509 코드 서명 인증서(`MouseLock Code Signing`, Hardened Runtime)로 서명되어 있습니다. 다른 Mac에서 처음 열 때 보안 경고가 뜨면 **시스템 설정 → 개인정보 보호 및 보안 → 그래도 열기**로 실행하거나 직접 빌드해 서명하세요.
2. **손쉬운 사용 권한 허용**: 처음 실행하면 설정 창 상단에 권한 안내가 표시됩니다. **시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용**에서 `MouseLock`을 켜주세요.
3. **감도 맞추기**: **감도 & 가속** 탭에서 현재 DPI, Windows DPI, 속도 단계(기본 `6/11`), 포인터 정확도 향상 여부를 입력합니다.
4. **플레이**: 등록된 게임(리그 오브 레전드 등)은 창을 앞으로 가져오면 자동 잠금됩니다. 미등록 게임은 커서를 창 안에 두고 **`⌃⌥L`**을 누르면 됩니다.

## 단축키 및 조작

| 조작 | 동작 |
| :--- | :--- |
| **`⌃⌥L`** | 수동 잠금 켜기/끄기 (커서 가두기를 끄면 전체 앱 감도 보정 전환) |
| **`오른쪽 Option` 길게 누르기** | 게임을 나가지 않고 임시로 커서 풀기 (`Fn` / `⌃⌥` / `사용 안 함` 변경 가능) |
| **`⌘Tab` · Spotlight · Mission Control** | 자동으로 잠금 일시 정지, 게임 창 복귀 시 자동 재잠금 |
| **메뉴 막대 → 3초 후 활성화** | 다른 앱과 `⌃⌥L` 단축키가 겹칠 때 지연 활성화 |
| **메뉴 막대 → 완전히 해제** | 현재 잠금 세션 완전 종료 |

## 직접 빌드 및 서명

Apple Silicon Mac(macOS 13 이상)과 Xcode Command Line Tools만 있으면 외부 패키지 없이 바로 빌드됩니다.

```bash
# 단위 테스트 실행 (감도, 125~8000Hz 정규화, 상태 머신, v1 설정 마이그레이션)
./test.sh

# (최초 1회 권장) 로컬 X.509 코드 서명 인증서 발급 — 재빌드 시 손쉬운 사용 권한 유지
./scripts/setup-cert.sh

# 앱 빌드 및 코드 서명 (출력: build/MouseLock.app)
./build.sh

# 서명된 DMG, ZIP, SHA256SUMS.txt 생성 (출력: build/release/)
./scripts/release.sh
```

키체인 신뢰 설정, Apple `Developer ID Application` 서명, `xcrun notarytool` 공증, GitHub Actions 자동 릴리스 설정은 [docs/RELEASE.md](docs/RELEASE.md)에 정리해 두었습니다.

<details>
<summary><b>아키텍처 및 설계 문서</b></summary>

- [GLOSSARY.md](GLOSSARY.md) — 입력 엔진·세션 상태·배포 파이프라인 용어 정리
- [ADR-0001](docs/adr/0001-high-polling-event-tap-architecture.md) — 전용 고폴링 이벤트 탭 스레드, 워프 병합, 폴링레이트 정규화 가속
- [ADR-0002](docs/adr/0002-auto-suspend-session-and-game-profiles.md) — 창 전환 자동 일시 정지·재잠금 상태 머신 및 게임 프로필
- [ADR-0003](docs/adr/0003-signing-packaging-and-distribution.md) — 코드 서명, Hardened Runtime, 공증 및 DMG 릴리스 파이프라인
- [CHANGELOG.md](CHANGELOG.md) — 버전별 변경 이력

</details>
