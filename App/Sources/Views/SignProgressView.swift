import SwiftUI

// MARK: - 签名进度页（P2）
// UDID 目前手动输入（P2 临时方案，P3 改 minimuxer 自动获取）；之后按步骤跑流水线

@MainActor
struct SignProgressView: View {
    let pending: PendingSign

    @StateObject private var pipeline = SigningPipeline.shared
    @State private var udid: String = KeychainStore.shared.loadDeviceUDID() ?? ""
    @State private var result: SignedApp?
    @State private var failedMessage: String?

    private var udidReady: Bool {
        !udid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            // UDID（P2 临时手动输入）
            Section {
                TextField("输入本机 UDID", text: $udid)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
            } header: {
                Text("设备 UDID")
            } footer: {
                Text("P2 临时方案：手动输入 UDID，用于在苹果账号下注册本机。P3 将改为自动获取。")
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
                    Text("IPA 已保存，可在 P3 安装到本机。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                failedMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
