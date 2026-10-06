import Foundation
import SideSign
import UserNotifications

// MARK: - 后台自动续签（P4）
// 只更换 provisioning profile，不重装 App 本体。
// 触发入口：Background Fetch（AppDelegate）/ 设置页手动按钮 / App Intent（快捷指令）。
// 诚实说明：iOS 决定 Background Fetch 的唤醒频率，代码无法控制；
// 因此续签是"尽力而为"，失败靠本地通知提醒用户手动处理。
@MainActor
final class RefreshManager: ObservableObject {
    static let shared = RefreshManager()

    private let portal = DeveloperPortal()
    private let channel = DeviceChannel.shared

    /// 提前几天开始续签
    private let refreshThresholdDays = 3

    @Published private(set) var isRefreshing = false

    private init() {}

    // MARK: - 续签结果
    struct RefreshResult {
        var refreshed: [(name: String, daysLeft: Int)] = []
        var upToDate: Int = 0
        var failed: [(name: String, reason: String)] = []
        var needsLogin = false
        var channelDown: String?
        var hasNewData: Bool { !refreshed.isEmpty }

        var summaryText: String {
            var parts: [String] = []
            if !refreshed.isEmpty {
                parts.append("已续签 \(refreshed.count) 个：" + refreshed.map { "\($0.name)（剩余\($0.daysLeft)天）" }.joined(separator: "、"))
            }
            if upToDate > 0 { parts.append("\(upToDate) 个无需续签") }
            for f in failed { parts.append("「\(f.name)」失败：\(f.reason)") }
            if needsLogin { parts.append("登录已失效，请打开 App 重新登录") }
            if let cd = channelDown { parts.append("设备通道不通：\(cd)") }
            return parts.isEmpty ? "没有需要续签的 App" : parts.joined(separator: "；")
        }
    }

    // MARK: - 主入口
    /// 续签 3 天内到期的 App。manual=true 表示用户手动触发（设置页 / 快捷指令）。
    func refreshDueApps(manual: Bool = false) async -> RefreshResult {
        guard !isRefreshing else { return RefreshResult() }
        isRefreshing = true
        defer { isRefreshing = false }

        var result = RefreshResult()
        let apps = SignedAppStore.shared.apps
        let due = apps.filter { $0.daysUntilExpiry <= refreshThresholdDays }
        result.upToDate = apps.count - due.count
        guard !due.isEmpty else {
            persistRun(result)
            return result
        }

        // 1. 会话：静默重登。需要 2FA 时直接抛错转通知（后台不静默等用户输码）。
        let authSession: AuthSession
        do {
            authSession = try await AuthManager.shared.ensureSession()
        } catch {
            result.needsLogin = true
            notify(title: "签名助手需要重新登录", body: "自动续签时登录已失效，请打开 App 重新登录 Apple ID。")
            persistRun(result)
            return result
        }
        let session = authSession.session
        guard let team = AuthManager.shared.team else {
            result.needsLogin = true
            persistRun(result)
            return result
        }

        // 2. 设备通道：配对 + WireGuard 隧道必须在线（否则装不进系统）
        do {
            try await ensureChannel()
        } catch {
            result.channelDown = error.localizedDescription
            notify(title: "自动续签失败", body: "设备通道不通，请打开 App 手动续签。\(error.localizedDescription)")
            persistRun(result)
            return result
        }

        // 3. 逐个续签（只换 profile，不重装 App）
        for app in due {
            do {
                let daysLeft = try await refreshOne(app, team: team, session: session)
                result.refreshed.append((app.name, daysLeft))
            } catch {
                let reason = SignError.from(error).errorDescription ?? error.localizedDescription
                result.failed.append((app.name, reason))
            }
        }
        if !result.failed.isEmpty {
            notify(title: "部分 App 续签失败", body: result.failed.map { "「\($0.0)」：\($0.1)" }.joined(separator: "\n"))
        }
        persistRun(result)
        return result
    }

    // MARK: - 单个 App 续签：重下 profile → 装进系统
    private func refreshOne(_ app: SignedApp, team: Team, session: Session) async throws -> Int {
        let bundleIDs = [app.bundleID] + (app.appexBundleIDs ?? [])
        let appIDs = try await portal.fetchAppIDs(for: team, session: session)
        var earliest = Date.distantFuture
        for bid in bundleIDs {
            guard let appID = appIDs.first(where: { $0.bundleIdentifier == bid }) else {
                throw SignError.portal("在开发者账号下找不到 App ID「\(bid)」，请删除记录后重新签名该 App")
            }
            let profile = try await portal.downloadProvisioningProfile(
                for: appID,
                isTeamProfile: true,
                team: team,
                session: session
            )
            try await channel.installProfile(profile.data)
            earliest = min(earliest, profile.expirationDate)
        }
        var updated = app
        updated.profileExpiry = (earliest == .distantFuture) ? Date().addingTimeInterval(7 * 86400) : earliest
        updated.lastRefreshAt = Date()
        SignedAppStore.shared.upsert(updated)
        return updated.daysUntilExpiry
    }

    // MARK: - 设备通道（后台版 InstallView 启动顺序：配对 → EMProxy → 隧道探测 → minimuxer）
    private func ensureChannel() async throws {
        channel.configure()
        let pairing: String
        do {
            pairing = try PairingManager.shared.activePairingContent()
        } catch {
            throw ChannelError.noPairingFile
        }
        try await channel.startEMProxy()
        switch await channel.probeTunnel() {
        case .ready:
            break
        case .refused:
            throw ChannelError.tunnelNoFoldback
        case .timeout:
            throw ChannelError.tunnelDown
        }
        try await channel.start(pairingFileContent: pairing)
        try await channel.ensureReady()
    }

    // MARK: - 本地通知 + 运行记录（设置页展示用）
    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "refresh-\(UUID().uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    private func persistRun(_ result: RefreshResult) {
        let defaults = UserDefaults.standard
        defaults.set(Date().timeIntervalSince1970, forKey: "P4.lastRunAt")
        defaults.set(result.summaryText, forKey: "P4.lastSummary")
    }

    /// 设置页读取：上次运行时间 / 摘要（跨启动持久化）
    static var lastRunInfo: (date: Date?, summary: String) {
        let defaults = UserDefaults.standard
        let ts = defaults.double(forKey: "P4.lastRunAt")
        let date: Date? = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        let summary = defaults.string(forKey: "P4.lastSummary") ?? "尚未运行过"
        return (date, summary)
    }
}
