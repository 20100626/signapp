import SwiftUI

// 签名助手 - P2：签名流水线（选 IPA → 门户全链 → 本机签名 → 重打包）
// P3 接入本机安装，P4 接入后台自动续签
// 技术方案见 docs: ~/workspace/goals/signapp/hidden_files/TECH_DESIGN.md

@main
struct SignApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

// MARK: - 根视图（@MainActor：持有 AuthManager 单例）
// 登录不再是进 App 的门槛：直接进首页，需要时才弹登录
@MainActor
struct RootView: View {
    @StateObject private var auth = AuthManager.shared

    var body: some View {
        HomeView()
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
    @State private var showLoginSheet = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if auth.isSignedIn {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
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
                        Button(role: .destructive) {
                            auth.signOut()
                        } label: {
                            Text("退出登录")
                        }
                    } else {
                        Button {
                            showLoginSheet = true
                        } label: {
                            HStack {
                                Image(systemName: "person.crop.circle.badge.plus")
                                    .foregroundStyle(.tint)
                                Text("登录 Apple ID")
                                Spacer()
                                Text("签名时需要")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("账号")
                } footer: {
                    Text("只有在签名或续签时才需要登录，平时不用登。")
                        .font(.caption)
                }

                Section("设备") {
                    NavigationLink {
                        PairingView()
                    } label: {
                        HStack {
                            Image(systemName: "cable.connector")
                                .foregroundStyle(.tint)
                            Text("配对管理")
                            Spacer()
                            Text(PairingManager.shared.hasPairingFile() ? "已配对" : "未配对")
                                .font(.caption)
                                .foregroundStyle(PairingManager.shared.hasPairingFile() ? .green : .secondary)
                        }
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
                        VStack(spacing: 8) {
                            Image(systemName: "app.badge")
                                .font(.system(size: 32))
                                .foregroundStyle(.tertiary)
                            Text("暂无已签名的 App")
                                .foregroundStyle(.tertiary)
                            Text("点「导入 IPA 并签名」开始")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    } else {
                        ForEach(store.apps) { app in
                            NavigationLink {
                                InstallView(app: app)
                            } label: {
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
                            }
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
            }
            .navigationTitle("签名助手")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showLoginSheet) {
                LoginView()
            }
        }
    }
}
