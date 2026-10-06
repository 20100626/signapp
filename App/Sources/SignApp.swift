import SwiftUI

// 签名助手 - P0 空壳
// P1 接入登录/2FA，P2 接入签名流水线，P3 接入本机安装，P4 接入后台自动续签
// 技术方案见 docs: ~/workspace/goals/signapp/hidden_files/TECH_DESIGN.md

@main
struct SignApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "signature")
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                Text("签名助手")
                    .font(.title)
                    .fontWeight(.bold)
                Text("P0 空壳版本")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("登录 / 签名 / 安装 / 自动续签即将到来")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .navigationTitle("签名助手")
        }
    }
}
