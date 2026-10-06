import Foundation
import Minimuxer

// MARK: - 配对管理器（P3）
// 配对文件存 Documents：PairingFile_RemoteRP.plist（无线配对）/ PairingFile_Lockdown.plist（电脑导入）。
// 无线配对走 minimuxer.wirelessPair（idevice Rust FFI 的 Remote Pairing 握手），三种模式：
//   ① 本机自配对（实验）：trigger 指向本机 Wi-Fi IP:49152，能否成功看 iOS 的 remotepairingd 配不配合
//   ② 广播模式：本机广播，另一台设备来连，本机显示 6 位 PIN
//   ③ 客户端模式：连另一台设备，本机输入对端屏幕上的 PIN

enum PairingError: LocalizedError {
    case invalidFile(String)
    case noPairingFile

    var errorDescription: String? {
        switch self {
        case .invalidFile(let d): return "配对文件无效：\(d)"
        case .noPairingFile: return "没有配对文件"
        }
    }
}

@MainActor
final class PairingManager {
    static let shared = PairingManager()

    static let remoteRPFileName = "PairingFile_RemoteRP.plist"
    static let lockdownFileName = "PairingFile_Lockdown.plist"

    private var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var remoteRPURL: URL { documents.appendingPathComponent(Self.remoteRPFileName) }
    private var lockdownURL: URL { documents.appendingPathComponent(Self.lockdownFileName) }

    // MARK: - 状态
    func hasPairingFile() -> Bool {
        FileManager.default.fileExists(atPath: remoteRPURL.path) ||
        FileManager.default.fileExists(atPath: lockdownURL.path)
    }

    /// 当前生效的配对文件内容（优先 rppairing）
    func activePairingContent() throws -> String {
        for url in [remoteRPURL, lockdownURL] {
            if let s = try? String(contentsOf: url, encoding: .utf8), !s.isEmpty {
                return s
            }
        }
        throw PairingError.noPairingFile
    }

    // MARK: - 从文件导入（电脑生成的 .plist / .mobiledevicepairing 兜底）
    func importPairingFile(from url: URL) throws {
        // security-scoped：从 DocumentPicker 来的 URL 需要先取访问权
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let dict = try parsePlist(data)
        let proto = try validatePairingDict(dict)
        let target = (proto == "rppairing") ? remoteRPURL : lockdownURL
        try data.write(to: target, options: Data.WritingOptions.atomic)
    }

    // MARK: - 配对文件校验（自研，不依赖 minimuxer 内部模块）
    /// 返回 "rppairing" 或 "lockdown"，键不全就抛错
    func validatePairingDict(_ dict: [String: Any]) throws -> String {
        let rpKeys = ["private_key", "public_key", "identifier"]
        if rpKeys.allSatisfy({ dict[$0] != nil }) { return "rppairing" }
        let ldKeys = ["WiFiMACAddress", "SystemBUID", "RootPrivateKey", "HostPrivateKey",
                      "HostID", "RootCertificate", "UDID", "EscrowBag",
                      "HostCertificate", "DeviceCertificate"]
        if ldKeys.allSatisfy({ dict[$0] != nil }) { return "lockdown" }
        throw PairingError.invalidFile("缺少必要字段（既不是 rppairing 也不是 lockdown 格式）")
    }

    private func parsePlist(_ data: Data) throws -> [String: Any] {
        do {
            let obj = try PropertyListSerialization.propertyList(from: data, format: nil)
            guard let dict = obj as? [String: Any] else {
                throw PairingError.invalidFile("不是 plist 字典格式")
            }
            return dict
        } catch let e as PairingError {
            throw e
        } catch {
            throw PairingError.invalidFile("解析失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 无线配对：广播模式（本机当主机，另一台设备来连）
    /// - onPin: 握手中产生的 6 位 PIN，UI 大字展示，用户在对端设备上输入
    /// - onReady: 开始广播（serviceID, port）
    func startBroadcast(hostName: String = "SignApp",
                        onPin: @escaping @Sendable (String) -> Void,
                        onReady: @escaping @Sendable (String, Int) -> Void,
                        completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        let muxer = Minimuxer.shared
        muxer.wirelessPair.onPinReceived = { pin in
            DispatchQueue.main.async { onPin(pin) }
        }
        muxer.wirelessPair.onReadyToPair = { sid, port in
            DispatchQueue.main.async { onReady(sid, port) }
        }
        muxer.wirelessPair.onRequestPin = nil
        muxer.wirelessPair.start(
            hostName: hostName,
            hostModel: "iPhone",
            outPath: documents.path,
            resolveFileName: nil
        ) { [weak self] result in
            switch result {
            case .success(let record):
                self?.handlePairSuccess(pairingFilePath: record.pairingFilePath, completion: completion)
            case .failure(let e):
                DispatchQueue.main.async { completion(.failure(e)) }
            }
        }
    }

    // MARK: - 无线配对：客户端模式（本机主动连对端）
    /// - requestPin: 需要用户输入对端屏幕上显示的 PIN 时回调，拿到 pin 后调 reply(pin)
    func triggerPair(ip: String, port: UInt16 = 49152,
                     hostName: String = "SignApp",
                     requestPin: @escaping @Sendable (@escaping @Sendable (String) -> Void) -> Void,
                     completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        let muxer = Minimuxer.shared
        muxer.wirelessPair.onPinReceived = nil
        muxer.wirelessPair.onReadyToPair = nil
        muxer.wirelessPair.onRequestPin = { reply in
            // reply 来自 minimuxer 非 Sendable API，用盒子包一层再传给 @Sendable 的 requestPin
            let box = ReplyBox(reply)
            requestPin({ pin in box.reply(pin) })
        }
        muxer.wirelessPair.trigger(
            targetIp: ip,
            targetPort: port,
            hostName: hostName,
            hostModel: "iPhone",
            outPath: documents.path,
            resolveFileName: nil
        ) { [weak self] result in
            switch result {
            case .success(let record):
                self?.handlePairSuccess(pairingFilePath: record.pairingFilePath, completion: completion)
            case .failure(let e):
                DispatchQueue.main.async { completion(.failure(e)) }
            }
        }
    }

    /// 本机自配对（实验）：trigger 指向本机 Wi-Fi IP 的 remotepairingd。
    /// iOS 是否响应、PIN 显示在哪，完全看系统心情，真机验证。
    func trySelfPair(requestPin: @escaping @Sendable (@escaping @Sendable (String) -> Void) -> Void,
                     completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        guard let ip = Self.wifiIPAddress() else {
            completion(.failure(PairingError.invalidFile("取不到本机 Wi-Fi IP（需连 Wi-Fi）")))
            return
        }
        triggerPair(ip: ip, port: 49152, requestPin: requestPin, completion: completion)
    }

    func stopPairing() {
        Minimuxer.shared.wirelessPair.stop()
    }

    // MARK: - 配对产物落盘
    private func handlePairSuccess(pairingFilePath: String,
                                   completion: @escaping (Result<URL, Error>) -> Void) {
        do {
            let src = URL(fileURLWithPath: pairingFilePath)
            let data = try Data(contentsOf: src)
            let dict = try parsePlist(data)
            let proto = try validatePairingDict(dict)
            let target = (proto == "rppairing") ? remoteRPURL : lockdownURL
            // 同一文件就不用拷了
            if src.path != target.path {
                try data.write(to: target, options: Data.WritingOptions.atomic)
            }
            DispatchQueue.main.async { completion(.success(target)) }
        } catch {
            DispatchQueue.main.async { completion(.failure(error)) }
        }
    }

    // MARK: - 本机 Wi-Fi IP
    static func wifiIPAddress() -> String? {
        var result: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            let addr = ptr.pointee.ifa_addr.pointee
            guard (flags & (IFF_UP | IFF_RUNNING | IFF_LOOPBACK)) == (IFF_UP | IFF_RUNNING),
                  addr.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ptr.pointee.ifa_name)
            guard name == "en0" else { continue }  // Wi-Fi 接口
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ptr.pointee.ifa_addr, socklen_t(addr.sa_len),
                           &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                result = String(cString: host)
                break
            }
        }
        return result
    }

    // MARK: - WireGuard 配置（给用户导入官方 WireGuard App）
    /// 与 EMProxy.xcframework v0.9.3 内置密钥对配套（同 SideStore.conf）。
    static let wireGuardConf: String = """
        [Interface]
        PrivateKey = AIIeeUDvk3NeAFJ9BWCQvPJize/9WZibMnGJ/0rt5k4=
        Address = 10.7.0.10/24

        [Peer]
        PublicKey = kHDoekeYhBvfW9a9UQ+UCmpbG423eejTjcjW+DT+JF0=
        AllowedIPs = 10.7.0.1/32
        Endpoint = 127.0.0.1:51820
        PersistentKeepalive = 25
        """
    static let wireGuardConfFileName = "SignApp-WireGuard.conf"
}

// MARK: - 小工具：把 minimuxer 的非 Sendable 回调包成 Sendable（一次性调用，线程安全）
private final class ReplyBox: @unchecked Sendable {
    let reply: (String) -> Void
    init(_ r: @escaping (String) -> Void) { reply = r }
}
