import SwiftUI

// 签名助手 - P2：签名流水线（选 IPA → 门户全链 → 本机签名 → 重打包）
// P3 接入本机安装，P4 接入后台自动续签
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

// MARK: - 首页（P2：签名入口 + 已签名列表）
@MainActor
struct HomeView: View {
    @ObservedObject private var auth = AuthManager.shared
    @StateObject private var store = SignedAppStore.shared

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
                    NavigationLink {
                        ImportView()
                    } label: {
                        HStack {
                            Image(systemName: "signature")
                                .foregroundStyle(.tint)
                            Text("导入 IPA 并签名")
                        }
                    }
                }

                Section("已签名") {
                    if store.apps.isEmpty {
                        Text("暂无已签名的 App")
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(store.apps) { app in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(app.name).font(.headline)
                                Text(app.bundleID)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("描述文件\(app.expiryText)")
                                    .font(.caption)
                                    .foregroundStyle(app.daysUntilExpiry < 0 ? .red : .secondary)
                            }
                            .padding(.vertical, 4)
                            .swipeActions {
                                Button(role: .destructive) {
                                    store.remove(app)
                                } label: {
                                    Text("删除")
                                }
                            }
                        }
                    }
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
