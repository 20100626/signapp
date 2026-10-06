# 签名助手 (SignApp)

基于 [SideSign](https://github.com/SideStore/SideSign) 的极简 iOS 签名工具：Apple ID 登录 → 导入 IPA → 签名安装 → 后台自动续签（免费 Apple ID 7 天证书）。

## 状态

P0：空壳 App，可编译出无签名 IPA。登录/签名/安装/续签按 P1–P4 接入。

## 构建

GitHub Actions（`macos-26` + Xcode 26.4）自动构建无签名 IPA，artifact 名 `SignApp-unsigned-ipa`。

## 许可证

AGPL-3.0（见 LICENSE）。本项目使用了 AGPL-3.0 许可的 SideSign 与 minimuxer，源码公开。
