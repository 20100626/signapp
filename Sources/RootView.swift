import SwiftUI
import WebKit

struct RootView: View {
    @StateObject private var controller = WebController()

    var body: some View {
        ZStack {
            Color(red: 0.02, green: 0.03, blue: 0.06).ignoresSafeArea()

            WebViewHost(controller: controller)
                .ignoresSafeArea()

            if controller.showLoading {
                LaunchView(progress: controller.progress, tip: controller.tip)
                    .transition(.opacity)
            }

            if controller.showRetry {
                RetryView(message: controller.failMessage) {
                    controller.retry()
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { controller.start() }
    }
}

/// 承载同一个 WKWebView 实例（避免 SwiftUI 重建时丢状态）
struct WebViewHost: UIViewRepresentable {
    let controller: WebController

    func makeUIView(context: Context) -> WKWebView {
        controller.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct LaunchView: View {
    let progress: Double
    let tip: String?

    var body: some View {
        ZStack {
            Color(red: 0.02, green: 0.03, blue: 0.06).ignoresSafeArea()
            VStack(spacing: 18) {
                Image("AppIconShow")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: Color(red: 0.37, green: 0.89, blue: 1).opacity(0.35), radius: 18)

                Text("帆 音")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(Color(red: 0.91, green: 0.95, blue: 1))
                    .tracking(6)

                Text(tip ?? "正在进入…")
                    .font(.system(size: 13))
                    .foregroundColor(Color(red: 0.56, green: 0.63, blue: 0.72))

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule()
                            .fill(
                                LinearGradient(colors: [Color(red: 0.37, green: 0.89, blue: 1),
                                                        Color(red: 0.48, green: 0.56, blue: 1)],
                                               startPoint: .leading, endPoint: .trailing)
                            )
                            .frame(width: max(24, geo.size.width * progress))
                    }
                }
                .frame(width: 168, height: 5)
            }
        }
    }
}

struct RetryView: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        ZStack {
            Color(red: 0.02, green: 0.03, blue: 0.06).ignoresSafeArea()
            VStack(spacing: 16) {
                Text("信号断了")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(Color(red: 0.91, green: 0.95, blue: 1))
                Text(message)
                    .font(.system(size: 13))
                    .multilineTextAlignment(.center)
                    .foregroundColor(Color(red: 0.56, green: 0.63, blue: 0.72))
                    .padding(.horizontal, 40)

                Button(action: onRetry) {
                    Text("点这里重试")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Color(red: 0.02, green: 0.07, blue: 0.12))
                        .frame(width: 210, height: 48)
                        .background(
                            LinearGradient(colors: [Color(red: 0.37, green: 0.89, blue: 1),
                                                    Color(red: 0.53, green: 0.57, blue: 1)],
                                           startPoint: .leading, endPoint: .trailing)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(.top, 6)
            }
        }
    }
}
