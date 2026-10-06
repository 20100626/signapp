import Foundation
import Security
import SideSign

// MARK: - 签名流程错误（全部中文，直接展示给用户）
enum SignError: LocalizedError {
    case notSignedIn
    case missingUDID
    case appIDLimitReached
    case bundleIDUnavailable(String)
    case invalidBundleID(String)
    case tooManyCertificates
    case parseFailed
    case portal(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "尚未登录，请先登录 Apple ID"
        case .missingUDID:
            return "缺少设备 UDID"
        case .appIDLimitReached:
            return "免费 Apple ID 的 App ID 名额用完了（上限 10 个），请前往 developer.apple.com 删除不用的 App ID 后重试"
        case .bundleIDUnavailable(let id):
            return "Bundle ID「\(id)」已被占用，换一个再试"
        case .invalidBundleID(let id):
            return "Bundle ID「\(id)」格式不正确"
        case .tooManyCertificates:
            return "证书数量达到上限（3 张），请前往 developer.apple.com 删除旧证书后重试"
        case .parseFailed:
            return "IPA 解析失败，文件可能已损坏"
        case .portal(let msg):
            return msg
        }
    }

    /// 把 SideSign 库的英文错误映射成中文（调用方均为 @MainActor）
    @MainActor
    static func from(_ error: Error) -> SignError {
        if let se = error as? SignError { return se }
        if let pe = error as? DeveloperPortalError {
            switch pe {
            case .maximumAppIDLimitReached: return .appIDLimitReached
            case .tooManyCertificates: return .tooManyCertificates
            case .bundleIdentifierUnavailable(let cause): return .bundleIDUnavailable(cause)
            case .invalidBundleIdentifier(let id): return .invalidBundleID(id)
            case .deviceAlreadyRegistered: return .portal("设备已注册")
            default: return .portal(AuthManager.friendlyMessage(for: pe))
            }
        }
        return .portal(error.localizedDescription)
    }
}

// MARK: - 签名步骤（UI 进度展示用）
enum SignStep: Int, CaseIterable {
    case preparing
    case device
    case certificate
    case appIDs
    case profiles
    case signing
    case packaging

    var title: String {
        switch self {
        case .preparing: return "准备中"
        case .device: return "注册设备"
        case .certificate: return "准备签名证书"
        case .appIDs: return "注册 App ID"
        case .profiles: return "下载描述文件"
        case .signing: return "签名中"
        case .packaging: return "重新打包"
        }
    }
}

// MARK: - 签名流水线（P2：选 IPA → 门户全链 → 本机签名 → 重打包；不含安装，安装是 P3）
@MainActor
final class SigningPipeline: ObservableObject {
    static let shared = SigningPipeline()

    @Published private(set) var step: SignStep = .preparing
    @Published private(set) var detail: String = ""
    @Published private(set) var isRunning = false

    private let portal = DeveloperPortal()
    private init() {}

    private func setStep(_ s: SignStep, detail d: String = "") {
        step = s
        detail = d
    }

    /// 执行完整签名流程。返回已签名记录。
    /// - Parameters:
    ///   - sourceIPA: Documents/Inbox 下的源 IPA
    ///   - finalBundleID: 用户确认页确定的主 Bundle ID（可编辑过）
    ///   - udid: 设备 UDID（P2 临时手动输入，P3 改自动获取）
    func sign(sourceIPA: URL, finalBundleID: String, udid: String) async throws -> SignedApp {
        guard !isRunning else { throw SignError.portal("签名正在进行中") }
        isRunning = true
        defer { isRunning = false }

        do {
            return try await run(sourceIPA: sourceIPA, finalBundleID: finalBundleID, udid: udid)
        } catch {
            throw SignError.from(error)
        }
    }

    private func run(sourceIPA: URL, finalBundleID: String, udid: String) async throws -> SignedApp {
        // ---- 0. 会话与团队 ----
        setStep(.preparing, detail: "检查登录状态")
        let authSession: AuthSession
        do {
            authSession = try await AuthManager.shared.ensureSession()
        } catch {
            throw SignError.notSignedIn
        }
        let session = authSession.session
        guard let team = AuthManager.shared.team else { throw SignError.notSignedIn }

        // ---- 1. 设备 ----
        setStep(.device, detail: "检查设备注册状态")
        let cleanUDID = udid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleanUDID.isEmpty else { throw SignError.missingUDID }
        _ = KeychainStore.shared.saveDeviceUDID(cleanUDID)
        let devices = try await portal.fetchDevices(for: team, session: session)
        if devices.first(where: { $0.identifier.uppercased() == cleanUDID }) == nil {
            setStep(.device, detail: "正在注册本机…")
            do {
                _ = try await portal.registerDevice(
                    name: "iPhone",
                    identifier: cleanUDID,
                    type: .iPhone,
                    team: team,
                    session: session
                )
            } catch let e as DeveloperPortalError {
                // 已注册属于正常情况（多端并发时），重新拉取即可
                if case .deviceAlreadyRegistered = e {
                    _ = try await portal.fetchDevices(for: team, session: session)
                } else {
                    throw e
                }
            }
        }

        // ---- 2. 证书 ----
        setStep(.certificate, detail: "检查签名证书")
        let keyStore: KeyStore
        let certs = try await portal.fetchCertificates(for: team, session: session)
        if certs.isEmpty {
            setStep(.certificate, detail: "正在创建新证书…")
            keyStore = try await portal.addCertificate(
                machineName: "SignApp",
                type: .development,
                to: team,
                session: session
            )
            // 私钥只在此时有，立即落钥匙串（P4 续签/重签用）
            if let p12 = try? keyStore.exportP12() {
                _ = KeychainStore.shared.saveP12(p12)
            }
        } else {
            // 已有证书：尝试用钥匙串里的 p12 恢复私钥；没有则新建一张
            if let p12 = KeychainStore.shared.loadP12(),
               let restored = try? KeyStore(p12Data: p12) {
                keyStore = restored
            } else {
                setStep(.certificate, detail: "正在创建新证书…")
                keyStore = try await portal.addCertificate(
                    machineName: "SignApp",
                    type: .development,
                    to: team,
                    session: session
                )
                if let p12 = try? keyStore.exportP12() {
                    _ = KeychainStore.shared.saveP12(p12)
                }
            }
        }

        // ---- 3. 解包 + 解析 ----
        setStep(.preparing, detail: "解包 IPA")
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("SignApp-\(UUID().uuidString)")
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let appDirURL = try fm.unzipAppBundle(at: sourceIPA, to: workDir)
        guard let bundle = AppBundle(fileURL: appDirURL) else { throw SignError.parseFailed }
        let originalBundleID = bundle.bundleIdentifier

        // 用户改过 Bundle ID 则重写 Info.plist（主 App + 每个 appex 前缀替换）
        if finalBundleID != originalBundleID {
            try rewriteBundleID(in: appDirURL, from: originalBundleID, to: finalBundleID)
        }

        // ---- 4. App ID（主 App + appex 逐个） ----
        setStep(.appIDs, detail: "正在注册 App ID…")
        let allBundleIDs: [String] = [finalBundleID] + bundle.appExtensions.map { appex in
            let old = appex.bundleIdentifier
            if old.hasPrefix(originalBundleID) {
                return finalBundleID + old.dropFirst(originalBundleID.count)
            }
            return old
        }
        // appex 的 Info.plist 若因改名需要同步，在重写时已处理；这里只做注册
        let existing = try await portal.fetchAppIDs(for: team, session: session)
        var appIDMap: [String: AppID] = [:]
        for bid in allBundleIDs {
            if let found = existing.first(where: { $0.bundleIdentifier == bid }) {
                appIDMap[bid] = found
            } else {
                setStep(.appIDs, detail: "注册 \(bid)")
                let created = try await portal.addAppID(
                    withName: bid,
                    bundleIdentifier: bid,
                    team: team,
                    session: session
                )
                appIDMap[bid] = created
            }
        }

        // ---- 5. 描述文件 ----
        setStep(.profiles, detail: "正在下载描述文件…")
        var profiles: [ProvisioningProfile] = []
        var earliestExpiry = Date.distantFuture
        for bid in allBundleIDs {
            guard let appID = appIDMap[bid] else { continue }
            setStep(.profiles, detail: "下载 \(bid) 的描述文件")
            let profile = try await portal.downloadProvisioningProfile(
                for: appID,
                isTeamProfile: true,
                team: team,
                session: session
            )
            profiles.append(profile)
            earliestExpiry = min(earliestExpiry, profile.expirationDate)
        }

        // ---- 6. 签名 ----
        setStep(.signing, detail: "正在签名（\(bundle.name)）…")
        let signer = AppBundleSigner(team: team, keyStore: keyStore)
        try await signer.signApp(at: appDirURL, provisioningProfiles: profiles)

        // ---- 7. 重打包 ----
        setStep(.packaging, detail: "正在打包 IPA")
        let repackedURL = try fm.zipAppBundle(at: appDirURL, compressionLevel: .none)

        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let signedDir = docs.appendingPathComponent("Signed")
        try? fm.createDirectory(at: signedDir, withIntermediateDirectories: true)
        let safeName = bundle.name.replacingOccurrences(of: "/", with: "_")
        let destURL = signedDir.appendingPathComponent("\(safeName)-signed.ipa")
        try? fm.removeItem(at: destURL)
        try fm.moveItem(at: repackedURL, to: destURL)

        // appex 列表供 P4 续签用（主 App 除外）
        let appexIDs = Array(allBundleIDs.dropFirst())
        let record = SignedApp(
            bundleID: finalBundleID,
            name: bundle.name,
            version: bundle.version,
            profileExpiry: earliestExpiry == .distantFuture ? Date().addingTimeInterval(7 * 86400) : earliestExpiry,
            ipaRelativePath: "Signed/\(destURL.lastPathComponent)",
            signedAt: Date(),
            appexBundleIDs: appexIDs.isEmpty ? nil : appexIDs,
            lastRefreshAt: nil
        )
        SignedAppStore.shared.upsert(record)
        return record
    }

    // MARK: - 改写 Bundle ID（用户在确认页编辑过时）

    private func rewriteBundleID(in appURL: URL, from old: String, to new: String) throws {
        // 主 App
        try rewritePlistBundleID(appURL: appURL, from: old, to: new)
        // appex：前缀替换
        let plugIns = appURL.appendingPathComponent("PlugIns")
        if let appexs = try? FileManager.default.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil) {
            for appex in appexs where appex.pathExtension.lowercased() == "appex" {
                try rewritePlistBundleID(appURL: appex, from: old, to: new)
            }
        }
    }

    private func rewritePlistBundleID(appURL: URL, from old: String, to new: String) throws {
        let plistURL = appURL.appendingPathComponent("Info.plist")
        guard var dict = NSDictionary(contentsOf: plistURL) as? [String: Any],
              let current = dict["CFBundleIdentifier"] as? String
        else { return }
        let updated: String
        if current == old {
            updated = new
        } else if current.hasPrefix(old) {
            updated = new + current.dropFirst(old.count)
        } else {
            return
        }
        dict["CFBundleIdentifier"] = updated
        (dict as NSDictionary).write(to: plistURL, atomically: true)
    }
}

// MARK: - KeychainStore 扩展：存 p12（P2 新增；私钥只存本机钥匙串）
extension KeychainStore {
    private enum P2Key: String {
        case p12Data = "p12Data"
    }

    func saveP12(_ data: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.quseqi.signapp.auth",
            kSecAttrAccount as String: P2Key.p12Data.rawValue,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemDelete(query as CFDictionary)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func loadP12() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.quseqi.signapp.auth",
            kSecAttrAccount as String: P2Key.p12Data.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
}
