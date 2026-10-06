import Foundation
import SideSign

// MARK: - Anisette 数据提供
// 登录强依赖外部 anisette 服务器（苹果一改校验或服务器挂则全网同类工具一起挂，命门）
// 策略：内置默认服务器 + 多服务器 failover + 用户可在设置里自配

enum AnisetteProvider {
    /// 默认服务器（已验证可用，2026-10-06 实测返回 anisette 头）
    static let builtInServers: [URL] = [
        URL(string: "https://ani.sidestore.io")!,
    ]

    private static let userServersKey = "AnisetteProvider.userServers"

    /// 用户自配服务器（设置页可改，存 UserDefaults 字符串数组）
    static var userServers: [URL] {
        get {
            let strings = UserDefaults.standard.stringArray(forKey: userServersKey) ?? []
            return strings.compactMap { URL(string: $0) }
        }
        set {
            UserDefaults.standard.set(newValue.map(\.absoluteString), forKey: userServersKey)
        }
    }

    static var activeServers: [URL] {
        let custom = userServers
        return custom.isEmpty ? builtInServers : custom
    }

    /// 取 anisette 数据；UUID + adiBlob 持久化在钥匙串，保持机器身份稳定
    static func fetchAnisetteData() async throws -> AnisetteData {
        let manager = AnisetteDataManager.shared
        let identifier = KeychainStore.shared.loadAnisetteUUID()
        let existingBlob = KeychainStore.shared.loadAnisetteAdiBlob()
        let servers = activeServers
        guard !servers.isEmpty else { throw AnisetteError.noServersConfigured }

        let (data, newBlob) = try await manager.fetchAnisetteDataWithFailover(
            servers: servers,
            identifier: identifier,
            existingAdiBlob: existingBlob
        )
        if let newBlob {
            KeychainStore.shared.saveAnisetteAdiBlob(newBlob)
        }
        return data
    }
}
