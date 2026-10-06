import Foundation
import Security
import SideSign

// MARK: - Keychain 存储
// 存：AuthSession(JSON)、Apple ID、Apple ID 密码、anisette UUID/adiBlob、deviceUDID
// accessibility 统一 .afterFirstUnlock（后台 fetch 时设备可能锁屏，沿用 SideStore 的选择）
// 注意：Apple ID 密码必须存——SideSign 无 refresh token，7 天静默重登是硬前提（用户已确认接受）

final class KeychainStore: Sendable {
    static let shared = KeychainStore()

    private let service = "com.quseqi.signapp.auth"
    private init() {}

    private enum Key: String {
        case authSession      = "authSession"
        case appleID          = "appleID"
        case appleIDPassword  = "appleIDPassword"
        case anisetteUUID     = "anisetteUUID"
        case anisetteAdiBlob  = "anisetteAdiBlob"
        case deviceUDID       = "deviceUDID"
    }

    // MARK: - 底层

    private func save(_ data: Data, for key: Key) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemDelete(query as CFDictionary)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    private func load(for key: Key) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private func delete(for key: Key) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - AuthSession

    func saveAuthSession(_ session: AuthSession) -> Bool {
        guard let data = try? JSONEncoder().encode(session) else { return false }
        return save(data, for: .authSession)
    }

    func loadAuthSession() -> AuthSession? {
        guard let data = load(for: .authSession) else { return nil }
        return try? JSONDecoder().decode(AuthSession.self, from: data)
    }

    // MARK: - Apple ID / 密码

    func saveAppleID(_ appleID: String) -> Bool {
        save(Data(appleID.utf8), for: .appleID)
    }

    func loadAppleID() -> String? {
        load(for: .appleID).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Apple ID 密码：仅存本机钥匙串，用于 7 天自动续签静默重登，不上传任何地方
    func savePassword(_ password: String, for appleID: String) -> Bool {
        // 密码与账号绑定存储，避免多账号串扰（v1 单账号，预留）
        _ = appleID
        return save(Data(password.utf8), for: .appleIDPassword)
    }

    func loadPassword() -> String? {
        load(for: .appleIDPassword).flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: - Anisette 身份（UUID + adiBlob 必须持久化，否则每次换机器身份可能被苹果风控）

    func loadAnisetteUUID() -> UUID {
        if let data = load(for: .anisetteUUID),
           let str = String(data: data, encoding: .utf8),
           let uuid = UUID(uuidString: str) {
            return uuid
        }
        let uuid = UUID()
        _ = save(Data(uuid.uuidString.utf8), for: .anisetteUUID)
        return uuid
    }

    func saveAnisetteAdiBlob(_ blob: Data) -> Bool {
        save(blob, for: .anisetteAdiBlob)
    }

    func loadAnisetteAdiBlob() -> Data? {
        load(for: .anisetteAdiBlob)
    }

    // MARK: - 设备 UDID（P3 用，minimuxer 配对通道获取后缓存）

    func saveDeviceUDID(_ udid: String) -> Bool {
        save(Data(udid.utf8), for: .deviceUDID)
    }

    func loadDeviceUDID() -> String? {
        load(for: .deviceUDID).flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: - 登出清理

    func clearAccount() {
        delete(for: .authSession)
        delete(for: .appleID)
        delete(for: .appleIDPassword)
    }
}
