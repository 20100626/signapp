import SwiftUI

// MARK: - 自动续签状态页（P4）
// 展示每个已签 App 的描述文件过期日 / 上次续签时间，以及后台上次运行情况。
@MainActor
struct RefreshStatusView: View {
    @ObservedObject private var store = SignedAppStore.shared
    @State private var refreshing = false
    @State private var resultText: String?

    private var lastRun: (date: Date?, summary: String) {
        RefreshManager.lastRunInfo
    }

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    var body: some View {
        List {
            Section {
                if let d = lastRun.date {
                    LabeledContent("上次运行", value: Self.dateFmt.string(from: d))
                } else {
                    LabeledContent("上次运行", value: "尚未运行过")
                }
                Text(lastRun.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("后台续签")
            } footer: {
                Text("iOS 决定后台唤醒频率（你越常打开本 App，唤醒越频繁）。长期不打开可能唤醒不足——也可在「快捷指令」里建个人自动化，定时调用「续签全部 App」。")
                    .font(.caption)
            }

            Section("已签名的 App") {
                if store.apps.isEmpty {
                    Text("暂无").foregroundStyle(.tertiary)
                } else {
                    ForEach(store.apps) { app in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(app.name).font(.headline)
                            Text("描述文件\(app.expiryText)")
                                .font(.caption)
                                .foregroundStyle(app.daysUntilExpiry <= 3 ? .orange : .secondary)
                            if let r = app.lastRefreshAt {
                                Text("上次续签：\(Self.dateFmt.string(from: r))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("尚未续签过")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section {
                Button {
                    refreshing = true
                    Task {
                        let r = await RefreshManager.shared.refreshDueApps(manual: true)
                        resultText = r.summaryText
                        refreshing = false
                    }
                } label: {
                    if refreshing {
                        ProgressView("续签中…")
                    } else {
                        Text("立即续签")
                    }
                }
                .disabled(refreshing)
                if let t = resultText {
                    Text(t)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("只续签 3 天内到期的描述文件；只换描述文件，不重装 App。")
                    .font(.caption)
            }
        }
        .navigationTitle("自动续签")
    }
}
