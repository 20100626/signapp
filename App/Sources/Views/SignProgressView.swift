import SwiftUI

// MARK: - 签名进度页（P2/P3）
// UDID：优先 minimuxer 自动获取（需先配对），失败时可手动输入兜底

@MainActor
struct SignProgressView: View {
    let pending: PendingSign

    @StateObject private var pipeline = SigningPipeline.shared
    @State private var udid: String = KeychainStore.shared.loadDeviceUDID() ?? ""
    @State private var result: SignedApp?
    @State private var failedMessage: String?
    @State private var fetchingUDID = false
    @State private var udidHint: String = ""
    @State private var showLoginSheet = false

    private var udidReady: Bool {
        !udid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            // UDID：自动获取优先，手动输入兜底
            Section {
                HStack {
                    TextField("设备 UDID", text: $udid)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                    Button {
                        autoFetchUDID()
                    } label: {
                        Text(fetchingUDID ? "获取中…" : "自动获取")
                    }
                    .disabled(fetchingUDID || pipeline.isRunning)
                }
                if !udidHint.isEmpty {
                    Text(udidHint).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("设备 UDID")
            } footer: {
                Text("自动获取需要先完成配对（首页 → 配对管理）。拿不到就手动输入，用于在苹果账号下注册本机。")
                    .font(.caption)
            }

            // 步骤进度
            Section("签名进度") {
                ForEach(SignStep.allCases, id: \.rawValue) { step in
                    HStack {
                        stepIcon(for: step)
                        Text(step.title)
                        Spacer()
                        if step == pipeline.step && pipeline.isRunning {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .foregroundStyle(rowColor(for: step))
                }
                if !pipeline.detail.isEmpty && pipeline.isRunning {
                    Text(pipeline.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // 结果
            if let result {
                Section("签名完成") {
                    LabeledContent("应用", value: result.name)
                    LabeledContent("Bundle ID", value: result.bundleID)
                    LabeledContent("描述文件有效期", value: result.expiryText)
                    NavigationLink {
                        InstallView(app: result)
                    } label: {
                        Text("安装到本机")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                }
            }

            if let failedMessage {
                Section {
                    Text(failedMessage)
                        .foregroundStyle(.red)
                        .font(.callout)
                } header: {
                    Text("签名失败")
                }
            }

            // 操作按钮
            Section {
                Button {
                    startSign()
                } label: {
                    Text(pipeline.isRunning ? "签名中…" : (failedMessage == nil && result == nil ? "开始签名" : "重新签名"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(pipeline.isRunning || !udidReady)
            }
        }
        .navigationTitle("签名")
        .navigationBarBackButtonHidden(pipeline.isRunning)
        .sheet(isPresented: $showLoginSheet) {
            LoginView()
        }
    }

    private func stepIcon(for step: SignStep) -> some View {
        Group {
            if result != nil {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else if failedMessage != nil {
                Image(systemName: "circle").foregroundStyle(.tertiary)
            } else if step.rawValue < pipeline.step.rawValue {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else if step == pipeline.step && pipeline.isRunning {
                Image(systemName: "circle.dotted").foregroundStyle(.tint)
            } else {
                Image(systemName: "circle").foregroundStyle(.tertiary)
            }
        }
    }

    private func rowColor(for step: SignStep) -> Color {
        if step == pipeline.step && pipeline.isRunning { return .primary }
        return .secondary
    }

    private func startSign() {
        result = nil
        failedMessage = nil
        Task {
            do {
                let record = try await pipeline.sign(
                    sourceIPA: pending.inboxURL,
                    finalBundleID: pending.finalBundleID.trimmingCharacters(in: .whitespacesAndNewlines),
                    udid: udid
                )
                result = record
            } catch {
                if case SignError.notSignedIn = error {
                    // 无会话：弹出登录，登完用户点"重新签名"
                    showLoginSheet = true
                } else {
                    failedMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    private func autoFetchUDID() {
        fetchingUDID = true
        udidHint = ""
        Task {
            do {
                let channel = DeviceChannel.shared
                channel.configure()
                // 需要配对文件先就绪
                let pairing = try PairingManager.shared.activePairingContent()
                try await channel.startEMProxy()
                try await channel.start(pairingFileContent: pairing)
                let fetched = try await channel.fetchUDID()
                udid = fetched
                udidHint = "已自动获取并保存。"
            } catch {
                udidHint = "自动获取失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)；可手动输入。"
            }
            fetchingUDID = false
        }
    }
}
