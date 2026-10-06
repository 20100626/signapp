import SwiftUI
import UniformTypeIdentifiers

// MARK: - 配对管理页（P3）
// 三种配对方式：①本机自配对（实验）②无线配对（另一台设备）③导入配对文件
// 另附 WireGuard 配置导出（本机安装通道需要官方 WireGuard App + 配置）

@MainActor
struct PairingView: View {
    @State private var hasFile = PairingManager.shared.hasPairingFile()
    @State private var status: String = ""
    @State private var isBusy = false

    // 广播模式
    @State private var broadcastPin: String? = nil
    @State private var broadcasting = false

    // 客户端模式
    @State private var targetIP: String = ""
    @State private var pinInput: String = ""
    @State private var awaitingPin = false
    @State private var pinReply: ((String) -> Void)? = nil
    @State private var pinTitle = ""

    @State private var showImporter = false
    @State private var showShare = false
    @State private var confURL: URL? = nil

    var body: some View {
        Form {
            Section("配对状态") {
                HStack {
                    Image(systemName: hasFile ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(hasFile ? .green : .secondary)
                    Text(hasFile ? "已有配对文件，可以本机安装" : "还没有配对文件")
                }
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                Button { selfPair() } label: {
                    Label("本机自配对（实验）", systemImage: "iphone")
                }
                .disabled(isBusy)
            } header: {
                Text("方式一")
            } footer: {
                Text("尝试让本机自己给自己配对，不需要电脑也不需要第二台设备。iOS 是否配合未知，失败请用下面两种方式。")
                    .font(.caption)
            }

            Section {
                Button { startBroadcast() } label: {
                    Label(broadcasting ? "停止广播" : "开始广播，等另一台设备来连",
                          systemImage: "antenna.radiowaves.left.and.right")
                }
                .disabled(isBusy && !broadcasting)

                if let pin = broadcastPin {
                    VStack(spacing: 8) {
                        Text("在另一台设备的配对界面输入：")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(pin)
                            .font(.system(size: 44, weight: .bold, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }

                HStack {
                    TextField("另一台设备的 IP", text: $targetIP)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                    Button("连接") { triggerPair() }
                        .disabled(isBusy || targetIP.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("方式二：无线配对（需要另一台苹果设备）")
            } footer: {
                Text("广播模式：本机显示 6 位 PIN，在对端设备上输入。客户端模式：输入对端 IP，本机输入对端屏幕上的 PIN。")
                    .font(.caption)
            }

            if awaitingPin {
                Section("输入配对码") {
                    Text(pinTitle).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        TextField("6 位数字", text: $pinInput)
                            .keyboardType(.numberPad)
                            .font(.system(.title2, design: .monospaced))
                        Button("确定") {
                            let p = pinInput.trimmingCharacters(in: .whitespaces)
                            pinReply?(p.isEmpty ? "000000" : p)
                            awaitingPin = false
                            pinInput = ""
                        }
                        Button("取消") {
                            pinReply?("000000")
                            awaitingPin = false
                            pinInput = ""
                            PairingManager.shared.stopPairing()
                            isBusy = false
                            status = "已取消配对"
                        }
                        .foregroundStyle(.red)
                    }
                }
            }

            Section {
                Button { showImporter = true } label: {
                    Label("从文件导入配对文件", systemImage: "doc.badge.plus")
                }
                .disabled(isBusy)
            } header: {
                Text("方式三：导入（电脑生成过一次就行）")
            } footer: {
                Text("在电脑上用 SideStore / AltServer / pymobiledevice3 生成一次配对文件（.plist / .mobiledevicepairing），传到手机后导入。")
                    .font(.caption)
            }

            Section {
                Button { exportConf() } label: {
                    Label("导出 WireGuard 配置", systemImage: "square.and.arrow.up")
                }
            } header: {
                Text("本机安装通道")
            } footer: {
                Text("安装 App 到本机还需要：① 在 App Store 安装官方 WireGuard；② 导入这里导出的配置并打开开关。配对成功后每次安装前保持 WireGuard 开着。")
                    .font(.caption)
            }
        }
        .navigationTitle("配对管理")
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.propertyList, .data],
                      allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                try PairingManager.shared.importPairingFile(from: url)
                hasFile = true
                status = "导入成功，配对文件已生效。"
            } catch {
                status = "导入失败：\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $showShare) {
            if let url = confURL {
                ShareSheet(url: url)
            }
        }
        .onDisappear {
            PairingManager.shared.stopPairing()
        }
    }

    // MARK: - 动作
    private func selfPair() {
        isBusy = true
        status = "正在尝试本机自配对…（需要连上 Wi-Fi）"
        PairingManager.shared.trySelfPair(requestPin: { reply in
            Task { @MainActor in
                pinTitle = "本机 remotepairingd 要求输入配对码（如果系统弹出了 PIN 请填入）："
                pinReply = reply
                awaitingPin = true
            }
        }, completion: { result in
            Task { @MainActor in pairDone(result) }
        })
    }

    private func startBroadcast() {
        if broadcasting {
            PairingManager.shared.stopPairing()
            broadcasting = false
            broadcastPin = nil
            isBusy = false
            status = "已停止广播"
            return
        }
        isBusy = true
        broadcasting = true
        status = "正在广播…在另一台设备上搜索并连接本机"
        PairingManager.shared.startBroadcast(
            onPin: { pin in
                Task { @MainActor in
                    broadcastPin = pin
                    status = "请在对端设备上输入上面的配对码"
                }
            },
            onReady: { _, _ in
                Task { @MainActor in status = "广播中，等待对端连接…" }
            },
            completion: { result in
                Task { @MainActor in pairDone(result) }
            }
        )
    }

    private func triggerPair() {
        let ip = targetIP.trimmingCharacters(in: .whitespaces)
        guard !ip.isEmpty else { return }
        isBusy = true
        status = "正在连接 \(ip)…"
        PairingManager.shared.triggerPair(ip: ip, requestPin: { reply in
            Task { @MainActor in
                pinTitle = "请输入对端设备屏幕上显示的 6 位配对码："
                pinReply = reply
                awaitingPin = true
            }
        }, completion: { result in
            Task { @MainActor in pairDone(result) }
        })
    }

    private func pairDone(_ result: Result<URL, Error>) {
        isBusy = false
        broadcasting = false
        broadcastPin = nil
        switch result {
        case .success(let url):
            hasFile = true
            status = "配对成功！文件已保存：\(url.lastPathComponent)"
        case .failure(let e):
            status = "配对失败：\(e.localizedDescription)"
        }
    }

    private func exportConf() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(PairingManager.wireGuardConfFileName)
        try? PairingManager.wireGuardConf.write(to: url, atomically: true, encoding: .utf8)
        confURL = url
        showShare = true
    }
}

// MARK: - 系统分享
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
