import SwiftUI
import SideSign

// MARK: - 登录页
@MainActor
struct LoginView: View {
    @ObservedObject private var auth = AuthManager.shared
    // 直接观察 2FA 协调器：pendingRequest 变化时必须刷新本视图，否则 2FA 弹窗弹不出、登录一直转圈
    @ObservedObject private var twoFactor = AuthManager.shared.twoFactor
    @Environment(\.dismiss) private var dismiss
    @State private var appleID: String = ""
    @State private var password: String = ""
    @State private var showPassword = false

    var body: some View {
        NavigationStack {
            Form {
                // 品牌头
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "signature")
                            .font(.system(size: 52, weight: .medium))
                            .foregroundStyle(.tint)
                            .padding(.top, 8)
                        Text("登录 Apple ID")
                            .font(.title3.bold())
                        Text("登录后即可为 IPA 签名\n密码仅保存在本机钥匙串，用于 7 天自动续签")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                Section {
                    TextField("Apple ID（邮箱）", text: $appleID)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        if showPassword {
                            TextField("密码", text: $password)
                        } else {
                            SecureField("密码", text: $password)
                        }
                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Apple ID 登录")
                } footer: {
                    Text("密码不会上传到任何地方。")
                        .font(.caption)
                }
                .disabled(isSigningIn)

                Section {
                    Button {
                        Task { await auth.signIn(appleID: appleID, password: password) }
                    } label: {
                        HStack {
                            Spacer()
                            if case .signingIn = auth.state {
                                ProgressView()
                                    .tint(.white)
                                Text("登录中…")
                            } else {
                                Text("登录").bold()
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSigningIn || !canSubmit)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                if case .failed(let message) = auth.state {
                    Section {
                        Label {
                            Text(message).font(.callout)
                        } icon: {
                            Image(systemName: "exclamationmark.circle.fill")
                        }
                        .foregroundStyle(.red)
                    }
                }

                Section {
                    NavigationLink("Anisette 服务器设置") {
                        AnisetteSettingsView()
                    }
                } footer: {
                    Text("登录依赖外部 anisette 服务器；若登录失败可尝试更换服务器。")
                        .font(.caption)
                }
            }
            .navigationTitle("登录 Apple ID")
            .onAppear {
                // 记住账号：预填上次登录的 Apple ID
                if appleID.isEmpty, let saved = KeychainStore.shared.loadAppleID() {
                    appleID = saved
                }
            }
            .onChange(of: auth.state) { newState in
                if case .signedIn = newState { dismiss() }
            }
            .sheet(isPresented: twoFactorPresented) {
                TwoFactorView(coordinator: twoFactor)
            }
        }
    }

    private var isSigningIn: Bool {
        if case .signingIn = auth.state { return true }
        return false
    }

    /// 输入完整才允许点登录
    private var canSubmit: Bool {
        !appleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    private var twoFactorPresented: Binding<Bool> {
        Binding(
            get: { twoFactor.pendingRequest != nil },
            set: { showing in
                if !showing { twoFactor.cancel() }
            }
        )
    }
}

// MARK: - Anisette 服务器设置（用户可自配）
struct AnisetteSettingsView: View {
    @State private var serversText: String = ""
    @State private var saved = false

    var body: some View {
        Form {
            Section {
                TextEditor(text: $serversText)
                    .frame(minHeight: 120)
                    .font(.body.monospaced())
                    .autocapitalization(.none)
                    .autocorrectionDisabled()
            } header: {
                Text("服务器列表")
            } footer: {
                Text("每行一个服务器地址，如 https://ani.sidestore.io。留空则使用内置默认。")
                    .font(.caption)
            }
            Section {
                Button("保存") {
                    let urls = serversText
                        .split(separator: "\n")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    AnisetteProvider.userServers = urls.compactMap { URL(string: $0) }
                    saved = true
                }
                if saved {
                    Text("已保存").foregroundStyle(.green).font(.callout)
                }
            }
        }
        .navigationTitle("Anisette 服务器")
        .onAppear {
            let current = AnisetteProvider.userServers
            serversText = current.isEmpty
                ? AnisetteProvider.builtInServers.map(\.absoluteString).joined(separator: "\n")
                : current.map(\.absoluteString).joined(separator: "\n")
        }
    }
}
