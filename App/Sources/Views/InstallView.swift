import SwiftUI

// MARK: - 安装到本机页（P3）
// 流程：配对检查 → 启动 EMProxy → 隧道探测 → 启动 minimuxer → 传包(AFC) → 安装

@MainActor
struct InstallView: View {
    let app: SignedApp

    enum Phase {
        case idle
        case preparing(String)   // 文案
        case sending
        case installing
        case done
        case failed(String)
    }

    @State private var phase: Phase = .idle
    @State private var detail: String = ""

    private var isRunning: Bool {
        switch phase {
        case .preparing, .sending, .installing: return true
        default: return false
        }
    }

    var body: some View {
        Form {
            Section("应用") {
                LabeledContent("名称", value: app.name)
                LabeledContent("Bundle ID", value: app.bundleID)
                LabeledContent("版本", value: app.version)
            }

            Section("安装进度") {
                phaseRow
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    startInstall()
                } label: {
                    Text(buttonTitle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRunning)

                NavigationLink {
                    PairingView()
                } label: {
                    Text("配对管理 / WireGuard 配置")
                }
                .disabled(isRunning)
            } footer: {
                Text("首次安装需要：① 完成配对（配对管理页）；② 在 App Store 安装官方 WireGuard 并导入配置、打开开关。")
                    .font(.caption)
            }
        }
        .navigationTitle("安装到本机")
        .navigationBarBackButtonHidden(isRunning)
    }

    @ViewBuilder
    private var phaseRow: some View {
        switch phase {
        case .idle:
            Label("就绪", systemImage: "circle")
                .foregroundStyle(.secondary)
        case .preparing(let text):
            HStack {
                ProgressView().controlSize(.small)
                Text(text)
            }
        case .sending:
            HStack {
                ProgressView().controlSize(.small)
                Text("正在传输安装包…")
            }
        case .installing:
            HStack {
                ProgressView().controlSize(.small)
                Text("正在安装，请稍候…")
            }
        case .done:
            Label("安装完成！请去桌面打开", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let msg):
            Label(msg, systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
        }
    }

    private var buttonTitle: String {
        switch phase {
        case .idle: return "开始安装"
        case .preparing, .sending, .installing: return "安装中…"
        case .done: return "重新安装"
        case .failed: return "重试"
        }
    }

    // MARK: - 安装流程
    private func startInstall() {
        let channel = DeviceChannel.shared
        channel.configure()
        Task {
            do {
                // 1. 配对文件
                phase = .preparing("检查配对文件…")
                let pairing: String
                do {
                    pairing = try PairingManager.shared.activePairingContent()
                } catch {
                    throw ChannelError.noPairingFile
                }

                // 2. EMProxy
                phase = .preparing("启动本机通道…")
                try await channel.startEMProxy()

                // 3. 隧道探测
                phase = .preparing("探测 WireGuard 隧道…")
                switch await channel.probeTunnel() {
                case .ready:
                    detail = "隧道正常"
                case .refused:
                    throw ChannelError.tunnelNoFoldback
                case .timeout:
                    throw ChannelError.tunnelDown
                }

                // 4. minimuxer 启动 + UDID
                phase = .preparing("连接设备…")
                try await channel.start(pairingFileContent: pairing)
                let udid = try await channel.fetchUDID()
                detail = "设备 UDID：\(udid.prefix(8))…"
                try await channel.ensureReady()

                // 5. 传包 + 安装
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let ipaURL = docs.appendingPathComponent(app.ipaRelativePath)
                guard FileManager.default.fileExists(atPath: ipaURL.path) else {
                    throw ChannelError.sendFailed("找不到已签名的 IPA 文件")
                }
                phase = .sending
                try await channel.send(ipaURL: ipaURL, bundleId: app.bundleID)
                phase = .installing
                try await channel.performInstall(bundleId: app.bundleID)
                phase = .done
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                phase = .failed(msg)
            }
        }
    }
}
