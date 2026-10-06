import AppIntents
import Foundation

// MARK: - 快捷指令：手动触发续签（P4）
// 用户可在"快捷指令" App 里建个人自动化（如每天凌晨 3 点）调用此操作，
// 作为 iOS 后台唤醒不足时的定时兜底 —— 比等系统启发式唤醒更可靠。
@available(iOS 16.0, *)
struct RefreshAllAppsIntent: AppIntent {
    static var title: LocalizedStringResource = "续签全部 App"
    static var description = IntentDescription("检查 3 天内到期的描述文件并自动续签")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let summary = await MainActor.run {
            await RefreshManager.shared.refreshDueApps(manual: true)
        }.summaryText
        return .result(dialog: IntentDialog(stringLiteral: summary))
    }
}
