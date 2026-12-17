# 掌桌 iOS 0.15 预览版

适用 iOS / iPadOS 16 及以上，首次配对需要支持实况文本扫描的设备。使用掌桌 0.15 或更新的 Mac 服务。此版本使用 SwiftUI、UIKit、AVFoundation 和系统钥匙串。

## 个人签名安装

发布页的 PalmDesk.ipa 为 arm64 真机包，带占位签名，未包含 Apple 开发者身份、个人描述文件或配对信息。

1. 下载 [PalmDesk.ipa](https://github.com/gpxn888/mac/releases/download/v0.15-ios-preview/PalmDesk.ipa) 和 [Sideloadly](https://sideloadly.io/)。
2. 用数据线连接并信任自己的 iPhone 或 iPad。在 Sideloadly 里选择设备，导入 IPA，使用自己的 Apple ID 签名安装。只在本地工具中完成登录。
3. 按设备提示信任开发者并开启开发者模式。免费个人签名通常 7 天到期，续签时使用相同账号和应用标识以便保留配对。[Apple 个人团队说明](https://developer.apple.com/support/compare-memberships/)

已有开发证书及其私钥、包含目标设备的开发描述文件时，可将 IPA 放在 ios 目录，运行 `bash ios/sign.sh /路径/开发描述文件.mobileprovision`。生成的 PalmDesk-signed.ipa 仅供个人使用。也可在装有 Xcode 的 Mac 上运行 `bash ios/build.sh` 构建待签包。

## 连接

- 已运行旧版服务时，先停止再启动新版。首次局域网使用双击「掌桌 iOS.command」。已配置异地中继的 Mac 可先启动「掌桌异地.command」，再双击「掌桌 iOS.command」。
- 两端接入同一私人 Wi-Fi。在掌桌里扫描 Mac 弹出的二维码，允许相机与本地网络访问。配对码只可用一次，三分钟到期，关闭二维码窗口后仍可能在有效期内使用。重新生成会替换未使用的旧码。
- 配对成功后选择局域网或异地连接。二维码中须有中继地址才会提供异地入口。Mac 地址变化时请重新扫码。重新配对会替换旧 iOS 授权，安卓和 iOS 可各保留一个配对，后连接的设备接管会话。
- 丢失设备时停止服务，删除 Mac 上的 `~/.local/share/palmdesk/iphone-pair.json` 后重启。手机移除配对只清除本地凭据。

## 操作与限制

首页支持搜索、运行中列表、长按打开或请求正常退出。窗口支持点按、单指滚动、双指缩放和平移、铺满和全览。轻点普通输入框即可打字，长按拖选后复制，长按输入框后粘贴。弹窗可在前台查看和处理。

目前使用 HTTPS 上的 H.264 窗口流，未接入 WebRTC 直连、后台推送和灵动岛。应用切到后台会暂停画面。Mac 端的测试程序可运行 `python3 dev/check_ios.py`，在独立回环服务和临时窗口验证传输、解码、点击与输入。测试不能替代真机验收。
