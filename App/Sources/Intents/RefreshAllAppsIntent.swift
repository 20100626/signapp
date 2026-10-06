import AppIntents
import Foundation

// MARK: - 快捷指令：手动触发续签（P4）
// 用户可在"快捷指令" App 里建个人自动化（如每天凌晨 3 点）调用此操作，
// 作为 iOS 后台唤醒不足时的定时兜底 —— 比等系统启发式唤醒更可靠。
@available(iOS 16.0, *)
struct RefreshAllAppsIntent: AppIntent {
    // static let：满足 AppIntent 协议的 { get } 要求，且并发安全（Swift 6）
    static let title: LocalizedStringResource = "续签全部 App"
    static let description = IntentDescription("检查 3 天内到期的描述文件并自动续签")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // 显式 @MainActor 标注：MainActor.run 的 body 必须是 @MainActor @Sendable
        let summary: String = await MainActor.run { @MainActor in
            await RefreshManager.shared.refreshDueApps(manual: true).summaryText
        }
        return .result(dialog: IntentDialog(stringLiteral: summary))
    }
}
