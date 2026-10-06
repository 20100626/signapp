import Foundation

// MARK: - 已签名 App 记录
// P2：签名完成后写入 Documents/Signed/，首页列表展示；P4 续签时读 profileExpiry 判断是否需要续
struct SignedApp: Codable, Identifiable, Hashable {
    var id: String { bundleID }

    let bundleID: String
    let name: String
    let version: String
    /// 描述文件过期日（免费号 7 天）。P4 续签依据，续签后更新。
    var profileExpiry: Date
    /// 签好 IPA 在 Documents 下的相对路径，如 "Signed/xxx-signed.ipa"
    let ipaRelativePath: String
    let signedAt: Date
    /// appex 的 Bundle ID 列表（P2 签名时写入，供 P4 续签；老记录为 nil 则只续主 App）
    var appexBundleIDs: [String]?
    /// 上次续签时间（P4 写入）
    var lastRefreshAt: Date?

    /// 过期剩余天数（负数表示已过期）
    var daysUntilExpiry: Int {
        Calendar.current.dateComponents([.day], from: Date(), to: profileExpiry).day ?? 0
    }

    var expiryText: String {
        let d = daysUntilExpiry
        if d < 0 { return "已过期 \(abs(d)) 天" }
        if d == 0 { return "今天过期" }
        return "剩余 \(d) 天"
    }
}

// MARK: - 已签名列表存储（Documents/signed_apps.json）
@MainActor
final class SignedAppStore: ObservableObject {
    static let shared = SignedAppStore()

    @Published private(set) var apps: [SignedApp] = []

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("signed_apps.json")
    }

    private init() { load() }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([SignedApp].self, from: data)
        else { apps = []; return }
        apps = list.sorted { $0.signedAt > $1.signedAt }
    }

    /// 新增或替换（同 bundleID 覆盖）
    func upsert(_ app: SignedApp) {
        apps.removeAll { $0.bundleID == app.bundleID }
        apps.insert(app, at: 0)
        persist()
    }

    func remove(_ app: SignedApp) {
        apps.removeAll { $0.bundleID == app.bundleID }
        // 同时删文件
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(app.ipaRelativePath)
        try? FileManager.default.removeItem(at: url)
        persist()
    }

    private func persist() {
        try? JSONEncoder().encode(apps).write(to: fileURL, options: .atomic)
    }
}
