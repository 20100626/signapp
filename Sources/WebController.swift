import Foundation
import Combine
import UIKit
import WebKit
import AVFoundation

/// 网页壳：加载帆音网页版，处理麦克风授权、外放、线路切换与失败兜底
final class WebController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {

    @Published var showLoading = true
    @Published var showRetry = false
    @Published var failMessage = ""
    @Published var tip: String? = "正在连接线路…"
    @Published var progress: Double = 0.08

    let webView: WKWebView

    private var progressObservation: NSKeyValueObservation?
    private var currentOrigin: URL?
    private var retryCount = 0
    private var pinggyTried = false

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        if #available(iOS 15.4, *) {
            config.preferences.isElementFullscreenEnabled = true
        }
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1)

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            let p = wv.estimatedProgress
            DispatchQueue.main.async { self?.progress = max(0.08, p) }
        }

        configureAudioSession()
    }

    /// 语音房必须要外放 + 允许蓝牙，否则声音走听筒、听起来像坏了
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord,
                                 mode: .default,
                                 options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP, .mixWithOthers])
        try? session.setActive(true)
    }

    func start() {
        showLoading = true
        showRetry = false
        pinggyTried = false
        failMessage = ""
        tip = "正在连接线路…"
        progress = 0.08

        EndpointResolver.resolve { [weak self] url in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let url = url {
                    self.tip = nil
                    self.load(url)
                } else {
                    self.showLoading = false
                    self.showRetry = true
                    self.failMessage = "线路都在切换，等 10 秒再点重试"
                    self.tip = nil
                }
            }
        }
    }

    func retry() {
        retryCount += 1
        start()
    }

    private func load(_ base: URL) {
        currentOrigin = base
        var req = URLRequest(url: base, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        // pinggy 免费隧道会给浏览器塞安全确认页，这个官方 header 直接跳过
        req.setValue("1", forHTTPHeaderField: "X-Pinggy-No-Screen")
        webView.load(req)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        progress = 0.12
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        showLoading = false
        showRetry = false
        configureAudioSession()
        detectTunnelScreen()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    private func fail(_ error: Error) {
        let ns = error as NSError
        // 用户主动取消（比如点了内页跳转）不算失败
        if ns.code == NSURLErrorCancelled { return }
        showLoading = false
        showRetry = true
        failMessage = "连不上线路，点重试会换一条"
        tip = nil
    }

    /// 兜底：万一还是被塞了 pinggy 的英文确认页，自动点掉再刷新
    private func detectTunnelScreen() {
        guard !pinggyTried else { return }
        webView.evaluateJavaScript("document.title") { [weak self] value, _ in
            guard let self = self else { return }
            guard let title = value as? String, title.lowercased().contains("pinggy") else { return }
            self.pinggyTried = true
            let js = """
            (function(){
              var list = document.querySelectorAll('button, a, input[type=submit]');
              for (var i = 0; i < list.length; i++) {
                var t = (list[i].textContent || list[i].value || '');
                if (/enter\\s*site/i.test(t)) { list[i].click(); return 1; }
              }
              return 0;
            })()
            """
            self.webView.evaluateJavaScript(js) { _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if let url = self.currentOrigin { self.load(url) }
                }
            }
        }
    }

    // MARK: - WKUIDelegate（麦克风 / 摄像头授权直接放行）

    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.grant)
    }
}
