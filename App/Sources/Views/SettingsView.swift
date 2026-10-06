import SwiftUI

// MARK: - 设置页（登录入口也在此，不再是启动门槛）
@MainActor
struct SettingsView: View {
    @ObservedObject private var auth = AuthManager.shared
    @State private var showLoginSheet = false

    private var appVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        return "\(v) (\(b))"
    }

    var body: some View {
        Form {
            Section {
                if auth.isSignedIn {
                    LabeledContent("Apple ID", value: auth.signedInAppleID ?? "-")
                    LabeledContent("团队", value: auth.team.map { "\($0.name)" } ?? "加载中…")
                    Button(role: .destructive) {
                        auth.signOut()
                    } label: {
                        Text("退出登录")
                    }
                } else {
                    Button("登录 Apple ID") {
                        showLoginSheet = true
                    }
                    Text("只有在签名或续签时才需要登录。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("账号")
            } footer: {
                Text("退出登录将清除本机钥匙串中的会话与密码。")
                    .font(.caption)
            }

            Section("高级") {
                NavigationLink("Anisette 服务器设置") {
                    AnisetteSettingsView()
                }
                NavigationLink("配对管理") {
                    PairingView()
                }
                NavigationLink("自动续签") {
                    RefreshStatusView()
                }
            }

            Section("关于") {
                LabeledContent("版本", value: appVersion)
                Text("基于 SideSign 开源库（AGPL-3.0）构建。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("设置")
        .sheet(isPresented: $showLoginSheet) {
            LoginView()
        }
    }
}
