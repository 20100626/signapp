import Foundation
import SideSign

// MARK: - 本地认证错误
enum AuthError: LocalizedError {
    case notSignedIn
    case twoFactorRequiredInBackground

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "尚未登录，请先登录 Apple ID"
        case .twoFactorRequiredInBackground:
            return "需要双重认证，请打开 App 手动登录"
        }
    }
}

// MARK: - 2FA 协调器
// 把 SideSign 的 verificationHandler（async 回调）桥接到 SwiftUI 弹窗：
// 回调进来时挂起 continuation，UI 展示 TwoFactorView，用户操作后 respond() 恢复执行
@MainActor
final class TwoFactorCoordinator: ObservableObject, @unchecked Sendable {
    @Published private(set) var pendingRequest: TwoFactorRequest?

    private var continuation: CheckedContinuation<TwoFactorResponse, Error>?

    func handle(_ request: TwoFactorRequest) async throws -> TwoFactorResponse {
        // 若有未完成的旧请求，先取消（理论上不会发生，防御性处理）
        if let old = continuation {
            continuation = nil
            pendingRequest = nil
            old.resume(throwing: DeveloperPortalError.userCancelled)
        }
        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            self.pendingRequest = request
        }
    }

    func respond(_ response: TwoFactorResponse) {
        guard let cont = continuation else { return }
        continuation = nil
        pendingRequest = nil
        cont.resume(returning: response)
    }

    func fail(_ error: Error) {
        guard let cont = continuation else { return }
        continuation = nil
        pendingRequest = nil
        cont.resume(throwing: error)
    }

    /// 用户划掉弹窗时调用：等同于取消本次 2FA
    func cancel() {
        respond(.cancel)
    }
}

// MARK: - 认证管理
@MainActor
final class AuthManager: ObservableObject {
    static let shared = AuthManager()

    enum State: Equatable {
        case signedOut
        case signingIn
        case signedIn(appleID: String)
        case failed(String)

        static func == (lhs: State, rhs: State) -> Bool {
            switch (lhs, rhs) {
            case (.signedOut, .signedOut), (.signingIn, .signingIn): return true
            case (.signedIn(let a), .signedIn(let b)): return a == b
            case (.failed(let a), .failed(let b)): return a == b
            default: return false
            }
        }
    }

    @Published private(set) var state: State = .signedOut
    @Published private(set) var team: Team?

    let twoFactor = TwoFactorCoordinator()
    private let portal = DeveloperPortal()
    private init() {}

    var isSignedIn: Bool {
        if case .signedIn = state { return true }
        return false
    }

    var signedInAppleID: String? {
        if case .signedIn(let id) = state { return id }
        return nil
    }

    // MARK: - 启动恢复（钥匙串有 session 则直接进首页，探活延后到首次使用）

    func restoreFromKeychain() {
        if let session = KeychainStore.shared.loadAuthSession() {
            state = .signedIn(appleID: session.account.appleID)
        } else {
            state = .signedOut
        }
    }

    // MARK: - 登录

    func signIn(appleID: String, password: String) async {
        let id = appleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !password.isEmpty else {
            state = .failed("请输入 Apple ID 和密码")
            return
        }
        state = .signingIn
        do {
            let session = try await performSignIn(appleID: id, password: password, allow2FA: true)
            try await finishSignIn(appleID: id, password: password, session: session)
        } catch {
            state = .failed(Self.friendlyMessage(for: error))
        }
    }

    private func performSignIn(appleID: String, password: String, allow2FA: Bool) async throws -> AuthSession {
        let anisette = try await AnisetteProvider.fetchAnisetteData()
        // 注意：闭包必须显式标注为 VerificationHandler（即 @Sendable），
        // 否则三元/if 推断会让闭包继承 @MainActor 隔离，导致无法转为 @Sendable
        let interactiveHandler: DeveloperPortal.VerificationHandler = { [twoFactor] request in
            try await twoFactor.handle(request)
        }
        let silentHandler: DeveloperPortal.VerificationHandler = { _ in
            throw AuthError.twoFactorRequiredInBackground
        }
        return try await portal.authenticate(
            appleID: appleID,
            password: password,
            anisetteData: anisette,
            xcodeVersion: "26.0",
            verificationHandler: allow2FA ? interactiveHandler : silentHandler
        )
    }

    private func finishSignIn(appleID: String, password: String, session: AuthSession) async throws {
        // 持久化：session JSON + Apple ID + 密码（密码是 7 天静默重登的硬前提）
        _ = KeychainStore.shared.saveAuthSession(session)
        _ = KeychainStore.shared.saveAppleID(appleID)
        _ = KeychainStore.shared.savePassword(password, for: appleID)

        let teams = try await portal.fetchTeams(for: session.account, session: session.session)
        guard let team = teams.first(where: { $0.type == .free }) ?? teams.first else {
            throw DeveloperPortalError.noTeams
        }
        self.team = team
        self.state = .signedIn(appleID: appleID)
    }

    // MARK: - 会话探活 + 静默重登（P4 后台续签用）

    /// 返回有效 session；401 则用钥匙串里的密码静默重登（2FA 会直接失败，由调用方处理）
    func ensureSession() async throws -> AuthSession {
        if let stored = KeychainStore.shared.loadAuthSession() {
            do {
                let teams = try await portal.fetchTeams(for: stored.account, session: stored.session)
                // 探活成功：补上 team（钥匙串恢复的 session 可能没走过 finishSignIn）
                if team == nil {
                    team = teams.first(where: { $0.type == .free }) ?? teams.first
                }
                if case .signedOut = state {
                    state = .signedIn(appleID: stored.account.appleID)
                }
                return stored
            } catch {
                guard Self.isUnauthorized(error) else { throw error }
                // session 过期，继续走静默重登
            }
        }
        guard let appleID = KeychainStore.shared.loadAppleID(),
              let password = KeychainStore.shared.loadPassword()
        else {
            throw AuthError.notSignedIn
        }
        let session = try await performSignIn(appleID: appleID, password: password, allow2FA: false)
        try await finishSignIn(appleID: appleID, password: password, session: session)
        return session
    }

    private static func isUnauthorized(_ error: Error) -> Bool {
        if let serverError = error as? ServerError,
           case .underlyingError(let code, _) = serverError,
           code == 401 {
            return true
        }
        return false
    }

    // MARK: - 登出

    func signOut() {
        KeychainStore.shared.clearAccount()
        team = nil
        state = .signedOut
    }

    // MARK: - 错误文案

    static func friendlyMessage(for error: Error) -> String {
        // 网络层错误：给中文提示，不直接抛英文
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return "连接超时，请检查网络后重试；也可去设置里更换 anisette 服务器"
            case .notConnectedToInternet, .networkConnectionLost:
                return "网络未连接，请检查网络后重试"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "连不上登录服务器，请检查网络或更换 anisette 服务器后重试"
            default:
                return "网络错误，请检查网络后重试（\(urlError.code.rawValue)）"
            }
        }
        if let portalError = error as? DeveloperPortalError {
            switch portalError {
            case .incorrectCredentials: return "Apple ID 或密码不正确"
            case .appSpecificPasswordRequired:
                return "苹果要求该账号使用应用专用密码登录：前往 appleid.apple.com → 登录与安全 → 生成专用密码，回到这里用专用密码代替账号密码登录"
            case .requiresTwoFactorAuthentication: return "需要双重认证"
            case .incorrectVerificationCode: return "验证码不正确，请重试"
            case .tooManyAttempts: return "尝试次数过多，请稍后再试"
            case .userCancelled: return "已取消登录"
            case .noTeams: return "该 Apple ID 没有可用的开发团队"
            case .invalidAnisetteData: return "登录服务异常（anisette），请稍后重试或更换服务器"
            case .accountRepairRequired(_, let message): return message.isEmpty ? "账号需要修复，请按提示操作" : message
            default: return portalError.errorDescription ?? "登录失败"
            }
        }
        if let authError = error as? AuthError {
            return authError.errorDescription ?? "认证失败"
        }
        if let anisetteError = error as? AnisetteError {
            return "anisette 服务器不可用，请稍后重试或在设置中更换服务器（\(anisetteError.localizedDescription)）"
        }
        return error.localizedDescription
    }
}
