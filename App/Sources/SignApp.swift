import SwiftUI

// 签名助手 - P1：Apple ID 登录（含 2FA）+ Keychain 会话管理
// P2 接入签名流水线，P3 接入本机安装，P4 接入后台自动续签
// 技术方案见 docs: ~/workspace/goals/signapp/hidden_files/TECH_DESIGN.md

@main
struct SignApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

// MARK: - 根视图（@MainActor：持有 AuthManager 单例）
@MainActor
struct RootView: View {
    @StateObject private var auth = AuthManager.shared

    var body: some View {
        Group {
            if auth.isSignedIn {
                HomeView()
            } else {
                LoginView()
            }
        }
        .onAppear {
            auth.restoreFromKeychain()
        }
    }
}

// MARK: - 首页（P1：账号状态；P2 起加签名功能）
@MainActor
struct HomeView: View {
    @ObservedObject private var auth = AuthManager.shared

    var body: some View {
        NavigationStack {
            List {
                Section("账号") {
                    HStack {
                        Text("Apple ID")
                        Spacer()
                        Text(auth.signedInAppleID ?? "-")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("团队")
                        Spacer()
                        Text(auth.team.map { "\($0.name)" } ?? "加载中…")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("签名") {
                    HStack {
                        Image(systemName: "signature")
                            .foregroundStyle(.tint)
                        Text("导入 IPA 并签名")
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    Text("P2 接入")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                Section {
                    Button(role: .destructive) {
                        auth.signOut()
                    } label: {
                        Text("退出登录")
                    }
                } footer: {
                    Text("退出登录将清除本机钥匙串中的会话与密码。")
                        .font(.caption)
                }
            }
            .navigationTitle("签名助手")
        }
    }
}
