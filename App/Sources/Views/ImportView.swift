import SwiftUI
import UniformTypeIdentifiers
import SideSign

// MARK: - IPA 导入：选文件 → 解析确认（P2）
// 流程：UIDocumentPicker 选 .ipa → 拷入 Documents/Inbox → 解包读 bundleID/名称/版本/图标 → 确认页（bundleID 可编辑）

// MARK: - 待签名信息（确认页 → 签名页之间传递）
struct PendingSign: Hashable {
    let inboxURL: URL      // Documents/Inbox 下的源 IPA
    let appName: String
    let appVersion: String
    let originalBundleID: String
    var finalBundleID: String
    let iconURL: URL?
}

// MARK: - 文件选择器（UIKit 桥接）
struct DocumentPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    var onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let ipaType = UTType(filenameExtension: "ipa") ?? .data
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [ipaType])
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker
        init(_ parent: DocumentPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            parent.onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

// MARK: - 导入页
@MainActor
struct ImportView: View {
    @State private var showPicker = false
    @State private var pending: PendingSign?
    @State private var error: String?
    @State private var isParsing = false

    var body: some View {
        Group {
            if let pending {
                ConfirmView(pending: pending)
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 48))
                        .foregroundStyle(.tint)
                    Text("导入 IPA 文件")
                        .font(.headline)
                    Text("从文件 App 或其他位置选择 .ipa，\n签名助手会在本机为它签名。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        showPicker = true
                    } label: {
                        Text(isParsing ? "解析中…" : "选择 IPA 文件")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isParsing)
                    .padding(.horizontal, 40)

                    if let error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(.horizontal)
                    }
                }
                .padding()
            }
        }
        .navigationTitle("导入 IPA")
        .sheet(isPresented: $showPicker) {
            DocumentPicker(
                onPick: { url in
                    showPicker = false
                    importIPA(from: url)
                },
                onCancel: { showPicker = false }
            )
        }
    }

    private func importIPA(from url: URL) {
        error = nil
        isParsing = true
        defer { isParsing = false }

        do {
            let fm = FileManager.default
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let inbox = docs.appendingPathComponent("Inbox")
            try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)

            // security-scoped：先取访问权再拷贝
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let dest = inbox.appendingPathComponent(url.lastPathComponent)
            try? fm.removeItem(at: dest)
            try fm.copyItem(at: url, to: dest)

            // 解包解析
            let tmp = fm.temporaryDirectory.appendingPathComponent("Parse-\(UUID().uuidString)")
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tmp) }

            let appDir = try fm.unzipAppBundle(at: dest, to: tmp)
            guard let bundle = AppBundle(fileURL: appDir) else {
                throw SignError.parseFailed
            }

            pending = PendingSign(
                inboxURL: dest,
                appName: bundle.name,
                appVersion: "\(bundle.version) (\(bundle.buildVersion))",
                originalBundleID: bundle.bundleIdentifier,
                finalBundleID: bundle.bundleIdentifier,
                iconURL: bundle.iconURL
            )
        } catch {
            self.error = SignError.from(error).errorDescription
        }
    }
}

// MARK: - 确认页（bundleID 可编辑）
@MainActor
struct ConfirmView: View {
    @State var pending: PendingSign
    @State private var navigateToSign = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    AppIconView(iconURL: pending.iconURL)
                    VStack(alignment: .leading) {
                        Text(pending.appName).font(.headline)
                        Text(pending.appVersion)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                TextField("Bundle ID", text: $pending.finalBundleID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if pending.finalBundleID != pending.originalBundleID {
                    Text("已修改，签名时将按新的 Bundle ID 注册")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Bundle ID")
            } footer: {
                Text("Bundle ID 决定了在苹果开发者账号下注册的 App ID。")
                    .font(.caption)
            }

            Section {
                Button {
                    navigateToSign = true
                } label: {
                    Text("开始签名")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(pending.finalBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .navigationTitle("确认信息")
        .navigationDestination(isPresented: $navigateToSign) {
            SignProgressView(pending: pending)
        }
    }
}

// MARK: - App 图标
struct AppIconView: View {
    let iconURL: URL?
    private let size: CGFloat = 52

    var body: some View {
        Group {
            if let iconURL,
               let data = try? Data(contentsOf: iconURL),
               let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
            } else {
                Image(systemName: "app.fill")
                    .resizable()
                    .foregroundStyle(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
