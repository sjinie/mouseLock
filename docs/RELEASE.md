# MouseLock 코드 서명 및 릴리스 가이드

이 문서는 로컬 개발 빌드에서 macOS 손쉬운 사용(TCC) 권한을 유지하는 방법과, 외부 배포용 DMG 패키지를 Apple Developer ID로 서명·공증(Notarization)하고 GitHub Actions로 자동 릴리스하는 절차를 다룹니다.

## 1. 로컬 코드 서명 인증서 발급 (TCC 권한 유지)

### ad-hoc 서명의 한계

`build.sh`는 사용 가능한 코드 서명 인증서를 찾지 못하면 임시 서명(`codesign --sign -`, ad-hoc)으로 폴백합니다. ad-hoc 바이너리는 macOS TCC(Transparency, Consent, and Control)가 손쉬운 사용 권한을 바이너리의 `cdhash`에 묶어 관리하므로 **다시 빌드할 때마다 권한이 무효화**됩니다. 또한 `SMAppService` 기반 **로그인 시 실행** 기능도 안정적인 코드 서명 번들을 요구합니다.

### `./scripts/setup-cert.sh`로 로컬 인증서 생성

로컬 빌드 전용 X.509 코드 서명 인증서(`MouseLock Code Signing`)를 생성해 로그인 키체인(`~/Library/Keychains/login.keychain-db`)에 등록하면 매 빌드마다 동일한 Designated Requirement가 유지되어 재빌드 후에도 손쉬운 사용 권한을 다시 허용하지 않아도 됩니다.

```bash
# 로컬 코드 서명 인증서 생성 및 로그인 키체인 등록
./scripts/setup-cert.sh
```

- OpenSSL 3/4(`pkcs12 -legacy` 플래그 자동 감지)와 macOS 기본 LibreSSL 모두 지원하며, RSA-4096 키와 `codeSigning` Extended Key Usage가 포함된 인증서를 생성합니다.
- 주요 옵션:
  - `--name "<인증서 이름>"`: 기본 이름(`MouseLock Code Signing`) 대신 다른 이름 사용
  - `--force`: 기존 인증서가 있어도 새로 발급
  - `--dry-run` / `--check`: 현재 키체인의 코드 서명 인증서 목록만 확인 (`security find-identity -p codesigning`)

### 키체인 신뢰 설정

인증서를 키체인에 가져온 뒤, 로컬 서명 검증이 신뢰 상태를 요구하면 다음 두 가지 방법 중 하나로 신뢰를 설정합니다.

- **키체인 접근(Keychain Access) 앱**: `로그인` 키체인에서 `MouseLock Code Signing` 인증서를 열고 **신뢰 → 코드 서명** 항목을 **항상 신뢰**로 변경합니다.
- **터미널 명령**:

```bash
security find-certificate -c "MouseLock Code Signing" -p ~/Library/Keychains/login.keychain-db > /tmp/MouseLock-Code-Signing.pem
security add-trusted-cert -d -r trustRoot -p codeSign -k ~/Library/Keychains/login.keychain-db /tmp/MouseLock-Code-Signing.pem
```

### `build.sh` 서명 ID 선택 우선순위

`./build.sh`는 아래 순서대로 서명 ID를 탐색해 `Entitlements.plist`(Hardened Runtime, 샌드박스 비활성)를 적용합니다.

1. 환경 변수 `MOUSELOCK_SIGN_IDENTITY`
2. 키체인의 `Developer ID Application: ...`
3. 키체인의 `Apple Development: ...`
4. 키체인의 `MouseLock Code Signing`
5. 위 항목이 모두 없으면 ad-hoc(`-`) 서명 (경고 출력)

> [!NOTE]
> MouseLock은 전역 `CGEventTap`과 `AXObserver`를 사용하므로 App Sandbox를 켤 수 없으며, Mac App Store 외부에서 직접 배포합니다.

---

## 2. 상용 배포용 Apple Developer ID 서명 및 공증

로컬 자체 서명 인증서는 개인 개발 환경의 TCC 유지용입니다. **다른 사용자의 Mac에서 Gatekeeper 경고 없이 실행하려면 Apple Developer Program에서 발급한 `Developer ID Application` 인증서와 Apple 공증(Notarization)이 반드시 필요합니다.**

### 사전 준비

1. 키체인에 `Developer ID Application: <이름> (<Team ID>)` 인증서 및 개인 키가 설치되어 있어야 합니다.
2. `xcrun notarytool`에 공증용 자격 증명을 등록합니다. (`scripts/release.sh`의 기본 프로필 이름은 `mouselock-notary`입니다.)

```bash
xcrun notarytool store-credentials "mouselock-notary" \
  --apple-id "<Apple ID 이메일>" \
  --team-id "<10자리 Team ID>" \
  --password "<앱 전용 암호>"
```

다른 프로필 이름을 쓰려면 `MOUSELOCK_NOTARY_PROFILE` 환경 변수나 `--notary-profile` 옵션을 지정하세요. 키체인 프로필 대신 `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_SPECIFIC_PASSWORD` 환경 변수 세 가지를 모두 설정해 전달할 수도 있습니다.

### 릴리스 패키지 빌드 및 공증 실행

```bash
./scripts/release.sh --require-developer-id --notarize
```

`scripts/release.sh`는 다음 순서로 동작합니다.

1. **테스트 실행**: `./test.sh`를 실행해 단위 테스트를 검증합니다. (`--skip-tests`로 생략 가능)
2. **앱 빌드 및 서명**: `./build.sh`를 실행해 `Developer ID Application` 인증서로 `--options runtime --timestamp --entitlements Entitlements.plist` 옵션을 적용해 서명하고 `codesign --verify --deep --strict`로 검증합니다. `--require-developer-id`가 지정된 경우 서명 주체가 `Developer ID Application:`으로 시작하지 않으면 즉시 실패합니다.
3. **DMG 및 ZIP 패키징**: `Info.plist`의 `CFBundleShortVersionString`을 읽어 `build/release/MouseLock-<version>-arm64.dmg`(`/Applications` 바로가기 포함)와 `MouseLock-<version>-arm64.zip`을 생성하고, DMG 파일 자체에도 코드 서명과 타임스탬프를 적용합니다.
4. **공증 및 스테이플링(`--notarize`)**:
   - `xcrun notarytool submit "$dmg" --wait`로 DMG를 Apple 공증 서버에 제출하고 완료될 때까지 대기합니다.
   - `xcrun stapler staple "$dmg"`로 공증 티켓을 DMG에 스테이플링합니다.
   - `spctl --assess --type open --context context:primary-signature -vvv "$dmg"`로 Gatekeeper 통과 여부를 검증합니다.
5. **체크섬 생성**: `build/release/SHA256SUMS.txt`에 DMG와 ZIP의 SHA-256 해시를 기록합니다.

---

## 3. GitHub Actions 자동 릴리스 (`.github/workflows/release.yml`)

저장소의 `.github/workflows/release.yml` 워크플로는 `macos-15` 러너에서 테스트·빌드·서명·공증·릴리스 업로드를 자동화합니다.

### 필요한 GitHub Secrets

| 시크릿 이름 | 설명 |
| :--- | :--- |
| `DEVELOPER_ID_CERT_P12` | `Developer ID Application` 인증서와 개인 키를 내보낸 `.p12` 파일의 Base64 인코딩 문자열 |
| `DEVELOPER_ID_CERT_PASSWORD` | `.p12` 파일 암호 |
| `APPLE_ID` | 공증에 사용할 Apple ID 이메일 |
| `APPLE_TEAM_ID` | Apple Developer Team ID |
| `APPLE_APP_SPECIFIC_PASSWORD` | Apple ID 앱 전용 암호 (`notarytool`용) |

`.p12` 파일을 Base64로 인코딩해 복사하는 예시는 다음과 같습니다.

```bash
base64 -i developer-id.p12 | pbcopy
```

### 트리거별 동작

- **버전 태그 푸시 (`v*`, 예: `git push origin v2.0.0`)**:
  - 위 5개 GitHub Secrets가 모두 설정되어 있는지 먼저 검증하며, 하나라도 비어 있으면 실패합니다.
  - 임시 키체인에 Developer ID 인증서를 가져온 뒤 `./scripts/release.sh --skip-tests --require-developer-id --notarize`를 실행합니다.
  - 서명·공증·스테이플링이 완료된 DMG, ZIP, `SHA256SUMS.txt`를 `MouseLock-release-preview` 아티팩트로 업로드하고, `softprops/action-gh-release@v2`를 통해 GitHub Release를 자동으로 생성합니다.
- **수동 실행 (`workflow_dispatch`)**:
  - GitHub Secrets가 아직 등록되지 않은 상태에서도 실행할 수 있습니다. 시크릿이 없으면 Developer ID 임포트와 공증을 건너뛰고 `./scripts/release.sh --skip-tests`로 프리뷰 아티팩트(`MouseLock-release-preview`)를 빌드해 업로드합니다.
