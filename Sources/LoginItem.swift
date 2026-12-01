import Foundation
import Security
import ServiceManagement

struct LoginItemManager {
    private var service: SMAppService { .mainApp }

    var isEnabled: Bool { service.status == .enabled }

    var isRegistered: Bool {
        service.status == .enabled || service.status == .requiresApproval
    }

    var statusDescription: String {
        switch service.status {
        case .enabled: return "활성화됨"
        case .requiresApproval: return "시스템 설정에서 승인 필요"
        case .notRegistered: return "꺼짐"
        case .notFound: return "서비스를 찾을 수 없음"
        @unknown default: return "상태를 확인할 수 없음"
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled, !isRegistered { try service.register() }
        if !enabled, isRegistered { try service.unregister() }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

struct SigningInfo {
    private static let localCertificatePrefix = "MouseLock Code Signing"

    static func currentDescription() -> String {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return "서명 정보를 읽을 수 없음" }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return "서명 정보를 읽을 수 없음"
        }
        var information: CFDictionary?
        let status = SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        guard status == errSecSuccess, let details = information as? [String: Any] else { return "서명 정보를 읽을 수 없음" }
        let leaf = (details[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first
        let name = leaf.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        let validity = SecCodeCheckValidity(code, [], nil)
        let integrity = validity != errSecSuccess && name?.hasPrefix(localCertificatePrefix) == true
            ? SecStaticCodeCheckValidity(staticCode, [], nil) : validity
        let flags = details[kSecCodeInfoFlags as String] as? UInt32 ?? 0
        let adhocFlag: UInt32 = 0x0002 // CS_ADHOC in the code-directory flags.
        return description(certificateName: name, validity: validity, isAdHoc: flags & adhocFlag != 0,
                           integrity: integrity)
    }

    static func description(certificateName: String?, validity: OSStatus, isAdHoc: Bool,
                            integrity: OSStatus = errSecSuccess) -> String {
        if let name = certificateName {
            let local = name.hasPrefix(localCertificatePrefix)
            if validity == errSecSuccess { return local ? "\(name) (로컬 인증서 · 신뢰됨)" : name }
            if local && [errSecSuccess, errSecCSSignatureUntrusted, errSecNotTrusted,
                         errSecCreateChainFailed, errSecTrustSettingDeny].contains(integrity) {
                return "\(name) (로컬 인증서 · 신뢰 설정 필요)"
            }
        }
        guard validity == errSecSuccess else { return "유효한 코드 서명을 확인할 수 없음" }
        return isAdHoc ? "임시 서명 (Ad-hoc)" : "서명 인증서를 확인할 수 없음"
    }
}
