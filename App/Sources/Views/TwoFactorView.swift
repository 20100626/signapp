import SwiftUI
import SideSign

// MARK: - 双重认证页
// 由 TwoFactorCoordinator 驱动：pendingRequest 非空时由 LoginView 以 sheet 弹出
struct TwoFactorView: View {
    @ObservedObject var coordinator: TwoFactorCoordinator
    @State private var code: String = ""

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
        .onChange(of: coordinator.pendingRequest) { _ in
            code = ""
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
            codeEntryView(hint: "验证码已发送到你的受信任设备", error: error)

        case .sms(_, _, let error):
            codeEntryView(hint: "验证码已通过短信发送", error: error)

        case .voice(_, _, let error):
            codeEntryView(hint: "验证码将通过语音来电告知", error: error)
        }
    }

    private func codeEntryView(hint: String, error: String?) -> some View {
        Form {
            Section {
                Text(hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("6 位验证码", text: $code)
                    .keyboardType(.numberPad)
                    .onChange(of: code) { _, newValue in
                        let digits = newValue.filter(\.isNumber)
                        code = String(digits.prefix(6))
                    }
                    .submitLabel(.go)
                    .onSubmit { submitCode() }
            }
            if let error, !error.isEmpty {
                Section {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }
            Section {
                Button("验证") { submitCode() }
                    .disabled(code.count != 6)
            }
        }
    }

    private func submitCode() {
        guard code.count == 6 else { return }
        coordinator.respond(.verificationCode(code))
    }
}
