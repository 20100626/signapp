import SwiftUI
import SideSign

// MARK: - 双重认证页
// 由 TwoFactorCoordinator 驱动：pendingRequest 非空时由 LoginView 以 sheet 弹出
struct TwoFactorView: View {
    @ObservedObject var coordinator: TwoFactorCoordinator

    var body: some View {
        NavigationStack {
            Group {
                if let request = coordinator.pendingRequest {
                    requestView(for: request)
                } else {
                    ProgressView("等待验证请求…")
                }
            }
            .navigationTitle("双重认证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { coordinator.cancel() }
                }
            }
        }
    }

    @ViewBuilder
    private func requestView(for request: TwoFactorRequest) -> some View {
        switch request {
        case .selectDeliveryMethod(_, let phoneNumbers):
            List {
                Section("选择接收验证码的方式") {
                    Button {
                        coordinator.respond(.requestTrustedDevice)
                    } label: {
                        Label("受信任设备", systemImage: "iphone")
                    }
                    ForEach(phoneNumbers) { phone in
                        Button {
                            coordinator.respond(.requestSMS(phoneID: phone.id))
                        } label: {
                            Label("短信 \(phone.number)", systemImage: "message")
                        }
                        Button {
                            coordinator.respond(.requestVoice(phoneID: phone.id))
                        } label: {
                            Label("语音来电 \(phone.number)", systemImage: "phone")
                        }
                    }
                }
            }

        case .trustedDevice(let error):
            CodeEntryView(
                hint: "验证码已发送到你的受信任设备",
                error: error,
                onSubmit: { coordinator.respond(.verificationCode($0)) }
            )
            .id("code-device-\(error ?? "")")

        case .sms(_, _, let error):
            CodeEntryView(
                hint: "验证码已通过短信发送",
                error: error,
                onSubmit: { coordinator.respond(.verificationCode($0)) }
            )
            .id("code-sms-\(error ?? "")")

        case .voice(_, _, let error):
            CodeEntryView(
                hint: "验证码将通过语音来电告知",
                error: error,
                onSubmit: { coordinator.respond(.verificationCode($0)) }
            )
            .id("code-voice-\(error ?? "")")
        }
    }
}

// MARK: - 验证码输入（独立视图：request 变化时 .id() 变化，@State 自动重置）
private struct CodeEntryView: View {
    let hint: String
    let error: String?
    let onSubmit: (String) -> Void

    @State private var code: String = ""

    var body: some View {
        Form {
            Section {
                Text(hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("6 位验证码", text: Binding(
                    get: { code },
                    set: { code = String($0.filter(\.isNumber).prefix(6)) }
                ))
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode) // 短信验证码自动填充
                .submitLabel(.go)
                .onSubmit { submit() }
            }
            if let error, !error.isEmpty {
                Section {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }
            Section {
                Button("验证") { submit() }
                    .disabled(code.count != 6)
            }
        }
    }

    private func submit() {
        guard code.count == 6 else { return }
        onSubmit(code)
    }
}
