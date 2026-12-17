# 掌桌 0.12 预览版 · 直连与高清文字

## 怎么用

已配对的 0.11 用户更新 Mac 源码和 Android APK 后，运行「停止掌桌.command」再运行「掌桌异地.command」。沿用有效配对。首次使用时按 [初始配对说明](https://github.com/gpxn888/mac/blob/main/native/REMOTE.md) 配置 SSH 目标并插线配对。Mac 需 Go 1.24 或更高版本，首次启动联网构建直连组件。此 APK 适用于 arm64-v8a Android 设备。

- 平时打开掌桌会先试局域网。局域网不可用时，经已配对的 VPS 链路协商 WebRTC，直连不成功则保留中继。
- 想在同一个 Wi-Fi 验证直连组件，在首页点右上角「更多操作」→「连接方式」→「异地连接 · 优先 P2P」。以首页最后显示的「P2P 直连」或「异地中继」为准。「仅用 VPS 中继」用于对照测试。
- 在窗口顶部查看实际分辨率、HEVC 标识和触控通道往返毫秒数。该数值不包含编码、显示和应用响应耗时。更多操作里的「传输画质」可切换自适应、高清、均衡、省流。远程默认自适应。
- WebRTC 直连默认长边上限 2560、36 帧，中继默认 2048、30 帧。原始窗口像素不足时，先开启高清虚拟屏。接收延迟增加时降低码率，拥堵时降低采集帧率，静止后补发关键帧。HEVC 解码失败会尝试 H.264。
- 输入使用独立的 TLS 长连接，按顺序发送连续手势。已发出但未确认的操作不会自动重发。重连后先确认 Mac 状态再继续操作。

## 网络和限制

Mac 通过已有 SSH 会话在 VPS 临时运行限速的 IPv4 STUN Binding 服务，使用 UDP 18996。TCP 18996 继续承担加密协商和中继。停止 Mac 服务时一同结束。不改 SSH 配置或防火墙。两端通过加密信令交换 ICE 地址，使用 Pion WebRTC 数据通道，内部继续校验 USB 配对的 Mac 证书。中继不可达时无法发起新的跨网协商。对称 NAT、禁用 UDP 或 VPN 路由可能导致回退。视频仍使用可靠传输，严重丢包时可能积压。

## 本次验证

同一 Wi-Fi 上的平板通过 P2P 连接独立测试窗口，确认 1600 × 1000 HEVC 画面、中心点击和双向连续滚动。触控探测一次为 12 ms，强制中继一次为 719 ms。Mac 与 VPS 临时测试端另外完成公网 WebRTC 随机数据回显，7 次为 221–282 ms。不同路径的结果不能等同于平板蜂窝网络实测。

本地回归使用 python3 -m unittest test_native_view test_relay test_remote、python3 dev/check_peer.py 和 python3 dev/check_live.py --adaptive --editing。最后一项会暂用剪贴板。可选的 dev/check_wan_peer.py amd64 仅用于自有 Linux x86_64 VPS，会临时上传测试进程，退出后清理。开源依赖清单见 peer/go.mod，许可文本随 APK 收录在 assets/NOTICES.txt。
