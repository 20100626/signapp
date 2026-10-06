import UIKit
import UserNotifications

// MARK: - App 代理（P4）
// 职责：后台 Fetch 入口（续签触发点）+ 音频保活服务调度。
// 注意：Background Fetch 的唤醒频率完全由 iOS 启发式决定，代码无法控制 ——
// 用户越常打开 App，系统唤醒越频繁；长期不打开则可能唤醒不足，靠本地通知 + 快捷指令兜底。
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BackgroundAudioService.shared.ensureStarted()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        BackgroundAudioService.shared.ensureStarted()
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        BackgroundAudioService.shared.ensureStarted()
    }

    func application(
        _ application: UIApplication,
        performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        BackgroundAudioService.shared.ensureStarted()
        // 后台任务断言：给续签争取超过默认 fetch 窗口的时间（网络请求较多时需要）
        let bgTask = application.beginBackgroundTask(withName: "p4-refresh-profiles") {}
        Task { @MainActor in
            let result = await RefreshManager.shared.refreshDueApps()
            if result.hasNewData {
                completionHandler(.newData)
            } else if result.failed.isEmpty && !result.needsLogin && result.channelDown == nil {
                completionHandler(.noData)
            } else {
                completionHandler(.failed)
            }
            application.endBackgroundTask(bgTask)
        }
    }
}
