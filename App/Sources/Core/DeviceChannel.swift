import Foundation
import Network
import Minimuxer

// MARK: - 本机设备通道（P3）
// 对 minimuxer 的薄封装：EMProxy 本机回环 → 配对启动 → 传包 → 安装。
// 参考 SideStore 的 MinimuxerWrapper / EMProxyWrapper 实现思路，错误信息全部中文化。

enum ChannelError: LocalizedError {
    case noPairingFile
    case emproxyStartFailed(String)
    case tunnelDown
    case notReady(String)
    case udidUnavailable
    case sendFailed(String)
    case installFailed(String)
    case profileInstallFailed(String)
    case tunnelNoFoldback

    var errorDescription: String? {
        switch self {
        case .noPairingFile:
            return "没有配对文件，请先去「配对管理」完成配对或导入配对文件。"
        case .emproxyStartFailed(let d):
            return "本机通道启动失败：\(d)"
        case .tunnelDown:
            return "WireGuard 隧道不通。请确认：① 已在 App Store 安装 WireGuard；② 已导入配置并打开开关。"
        case .tunnelNoFoldback:
            return "隧道通了但本机通道没响应：请先关掉再重新打开 WireGuard 开关，然后重试。"
        case .notReady(let d):
            return "设备通道未就绪：\(d)"
        case .udidUnavailable:
            return "获取 UDID 失败，请检查配对文件是否有效。"
        case .sendFailed(let d):
            return "传输安装包失败：\(d)"
        case .installFailed(let d):
            return "安装失败：\(d)"
        case .profileInstallFailed(let d):
            return "安装描述文件失败：\(d)"
        }
    }
}

final class DeviceChannel: @unchecked Sendable {
    static let shared = DeviceChannel()

    private let muxer: any MinimuxerFacade = Minimuxer.shared
    private let lock = NSLock()
    private var _emproxyStarted = false
    private var _muxerStarted = false

    private var emproxyStarted: Bool {
        get { lock.withLock { _emproxyStarted } }
        set { lock.withLock { _emproxyStarted = newValue } }
    }
    private var muxerStarted: Bool {
        get { lock.withLock { _muxerStarted } }
        set { lock.withLock { _muxerStarted = newValue } }
    }

    // MARK: - 配置下发（App 启动时调一次）
    func configure() {
        _ = muxer.set(MinimuxerParams(
            backend: .idevice,
            remotePairingPort: 49152,
            deviceProbeTimeout: 250
        ))
    }

    // MARK: - EMProxy 本机回环
    /// 启动 WireGuard 服务端（UDP 127.0.0.1:51820），把发往 10.7.0.1 的包折返给本机 lockdownd。
    /// 前提：用户已在官方 WireGuard App 里导入配置并打开开关。
    func startEMProxy() async throws {
        if emproxyStarted { return }
        do {
            try await muxer.emproxy.start(host: "127.0.0.1", port: 51820)
            muxer.emproxy.setHandshakeClient(host: "10.7.0.1", port: 62078)
            emproxyStarted = true
        } catch {
            throw ChannelError.emproxyStartFailed(error.localizedDescription)
        }
    }

    func stopEMProxy() async {
        guard emproxyStarted else { return }
        do {
            try await muxer.emproxy.stop()
        } catch {
            // 停止失败不抛错，记个日志即可
        }
        emproxyStarted = false
    }

    // MARK: - 隧道探测
    enum TunnelProbe {
        case ready        // 全链路通：WireGuard 开 + EMProxy 在 + lockdownd 可达
        case refused      // 隧道通但对端没反应（EMProxy 可能没起）
        case timeout      // 隧道不通（WireGuard 没开或配置不对）
    }

    /// TCP 直连 10.7.0.1:62078，判断隧道是否打通。
    func probeTunnel(timeout: TimeInterval = 4) async -> TunnelProbe {
        await withCheckedContinuation { cont in
            let box = ConnBox(NWConnection(host: "10.7.0.1", port: 62078, using: .tcp))
            let gate = LockedBox(false)
            @Sendable func finish(_ r: TunnelProbe) {
                if gate.take() { return }
                box.conn.cancel()
                cont.resume(returning: r)
            }
            box.conn.stateUpdateHandler = { s in
                switch s {
                case .ready:
                    finish(.ready)
                case .failed(let e):
                    // ECONNREFUSED 说明包进去了隧道（对端没 listen），隧道本身是通的
                    if case .posix(let code) = e, code == .ECONNREFUSED {
                        finish(.refused)
                    } else {
                        finish(.timeout)
                    }
                case .cancelled:
                    finish(.timeout)
                default:
                    break
                }
            }
            box.conn.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                finish(.timeout)
            }
        }
    }

    // MARK: - minimuxer 启动
    private func bindMinimalConfig() async {
        await muxer.core.bindConnectionConfig(ConnectionConfigBinding(
            setTunnelIfaceIp: { _ in },
            setTunnelPeerIp: { _ in },
            setTunnelPeerSubnetMask: { _ in },
            setTunnelPeerReachable: { _ in },
            setTunnelIfaceSubnetMask: { _ in },
            getRemoteServerIp: { "" },
            setRemoteReachable: { _ in },
            getOverrideTunnelPeerIp: { "" },
            setOverrideTunnelPeerReachable: { _ in },
            getConnectionMode: { .localVPN }
        ))
    }

    /// 用配对文件启动 minimuxer 并校验。
    func start(pairingFileContent: String) async throws {
        await bindMinimalConfig()
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
        do {
            try await muxer.core.start(pairingFile: pairingFileContent, mountPath: docs)
            muxerStarted = true
        } catch let e as MinimuxerError {
            throw ChannelError.notReady(Self.describe(e))
        } catch {
            throw ChannelError.notReady(error.localizedDescription)
        }
    }

    /// 就绪门控：每次安装前调用。
    func ensureReady() async throws {
        let result = await muxer.core.isReady(withNetworkCheck: true, withDDIMountCheck: false)
        switch result {
        case .success(let ok):
            if !ok { throw ChannelError.notReady("通道自检未通过") }
        case .failure(let e):
            throw ChannelError.notReady(Self.describe(e))
        }
    }

    // MARK: - UDID（Keychain 缓存优先）
    func fetchUDID() async throws -> String {
        if let cached = KeychainStore.shared.loadDeviceUDID(), !cached.isEmpty {
            return cached
        }
        do {
            let udid = try await muxer.core.fetchUDID()
            guard !udid.isEmpty else { throw ChannelError.udidUnavailable }
            _ = KeychainStore.shared.saveDeviceUDID(udid)
            return udid
        } catch {
            throw ChannelError.udidUnavailable
        }
    }

    // MARK: - 安装两步：先传包（AFC），再调安装服务
    func send(ipaURL: URL, bundleId: String) async throws {
        let bytes: Data
        do {
            bytes = try Data(contentsOf: ipaURL)
        } catch {
            throw ChannelError.sendFailed("读取 IPA 文件失败")
        }
        do {
            try await muxer.core.sendIpaAfc(bundleId: bundleId, ipaBytes: bytes)
        } catch let e as MinimuxerError {
            throw ChannelError.sendFailed(Self.describe(e))
        } catch {
            throw ChannelError.sendFailed(error.localizedDescription)
        }
    }

    func performInstall(bundleId: String) async throws {
        do {
            try await muxer.core.installIpa(bundleId: bundleId)
        } catch let e as MinimuxerError {
            throw ChannelError.installFailed(Self.describe(e))
        } catch {
            throw ChannelError.installFailed(error.localizedDescription)
        }
    }

    // MARK: - P4：只安装描述文件（续签用，不重装 App 本体）
    func installProfile(_ data: Data) async throws {
        do {
            try await muxer.core.installProvisioningProfile(profile: data)
        } catch let e as MinimuxerError {
            throw ChannelError.profileInstallFailed(Self.describe(e))
        } catch {
            throw ChannelError.profileInstallFailed(error.localizedDescription)
        }
    }

    // MARK: - 错误中文化
    static func describe(_ e: MinimuxerError) -> String {
        switch e {
        case .noDevice(let d): return "找不到设备（\(d)）"
        case .noConnection(let d): return "无网络连接（\(d)）"
        case .notReachable(let d): return "设备不可达（\(d)），请检查 WireGuard 开关"
        case .noVPN(let d): return "VPN 未连接（\(d)）"
        case .invalidVPN(let d): return "VPN 无效（\(d)）"
        case .notStarted(let d): return "通道未启动（\(d)）"
        case .pairingNotLoaded(let d): return "配对文件未加载（\(d)）"
        case .invalidPairing(_, let reason): return "配对文件无效：\(reason)，请重新配对"
        case .muxerNotListening(let d): return "本地服务未监听（\(d)）"
        case .createLockdown(let d): return "连接设备服务失败（\(d)）"
        case .fetchUDID(let d): return "获取 UDID 失败（\(d)）"
        case .installApp(let d): return "安装服务失败（\(d)）"
        case .profileInstall(let d): return "描述文件安装失败（\(d)）"
        default: return e.localizedDescription
        }
    }
}

// MARK: - 小工具：NWConnection 包装（Network 框架线程安全，按队列调度）
private final class ConnBox: @unchecked Sendable {
    let conn: NWConnection
    init(_ c: NWConnection) { conn = c }
}

// MARK: - 小工具：线程安全的 Bool 盒子
private final class LockedBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool
    init(_ v: Bool) { value = v }
    /// 返回 true 表示"已经有人先拿走了"
    func take() -> Bool {
        lock.withLock {
            if value { return true }
            value = true
            return false
        }
    }
}
