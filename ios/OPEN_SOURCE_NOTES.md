# 远控方案对照与改进顺序

全屏桌面采用 [Apache Guacamole 1.6.0 的 Mouse.Touchpad](https://github.com/apache/guacamole-client/blob/1.6.0/guacamole-common-js/src/main/webapp/modules/Mouse.js)。Swift 移植见 Touchpad.swift 与 DesktopPad.swift，保留按累计移动速度加速、位置限幅、双指滚轮阈值和双指右键。UIKit 识别手势，增加速度上限、缩放坐标映射与松手提交拖拽。保留掌桌的 ScreenCaptureKit、VideoToolbox 和 Pion 传输。许可与声明在 ThirdParty/Guacamole，构建时合入应用的 NOTICES.txt。

| 项目 | 源码里值得参考的地方 | 掌桌如何使用 |
| --- | --- | --- |
| [LiveKit Swift](https://github.com/livekit/client-sdk-swift/blob/main/Sources/LiveKit/Views/SampleBufferVideoRenderer.swift) 和 [PiP 示例](https://github.com/livekit-examples/swift-example-collection/tree/main/minimal-pip) | 把视频显示与业务界面分开维护 | 保留一个持续存在的视频视图，在显示层挂到窗口时准备系统画中画。掌桌直接使用已编码帧。 |
| [Pipify](https://github.com/getsidetrack/swiftui-pipify/blob/main/Sources/PipifyController.swift) | 控制器的初始化、播放委托与音频会话管理 | 准备与启动分开，等待系统可播放状态，记录启动结果。画中画仅用于观看。 |
| [PeerTalk](https://github.com/rsms/peertalk/blob/master/peertalk/PTUSBHub.m) | Mac 经 usbmuxd 连接 iOS 监听端口 | 只选择 USB 类型的设备，iPhone 仅监听回环，由 Mac 建立反向通道。继续验证原有配对凭据与 TLS 证书。 |
| [Moonlight iOS](https://github.com/moonlight-stream/moonlight-ios/blob/master/Limelight/Stream/VideoDecoderRenderer.m) | 按屏幕刷新节奏安排解码与帧提交，等待关键帧再显示 | 后续对比当前直接入队的延迟。丢弃旧帧时必须维持 H.264 参考链或主动请求关键帧。 |
| [RustDesk](https://github.com/rustdesk/rustdesk/blob/master/flutter/lib/mobile/pages/remote_page.dart) | 将移动键盘、焦点和触控操作分开处理 | 继续校验 Mac 输入焦点，下一步做触控板模式、右键和键盘快捷键。 |

## 推荐的下一轮实验

1. **先量化延迟和清晰度。** 按线路显示握手耗时、往返时间、实际帧率、分辨率、待解码帧数和触控响应时间。只保留汇总数据。对比局域网、USB、P2P、中继的中位数和第 95 百分位。
2. **分开处理交互与静止画面。** 滚动或拖动时减少排队，停止后补发高质量帧。用相同文本窗口对比小字边缘和触控延迟。优先保证输入和视频畅通，大文件上传按队列压力限速。
3. **改善精细操作。** 增加可切换的触控板模式、精确指针、右键、修饰键和拖拽锁定。保留当前直接触摸模式，按设备记忆选择。
4. **再评估传输架构。** 当前 WebRTC 使用数据通道承载 TLS。可用相同网络条件比较独立视频轨与控制通道，测量丢包时的卡顿和恢复时间后再决定是否切换。

网页推送受 [WebKit 的主屏幕网页应用机制](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/) 和 [openWindow 的用户激活条件](https://developer.mozilla.org/en-US/docs/Web/API/Clients/openWindow) 约束。网页入口保留明确的手动跳转，原生通知直接在应用内解析编号。系统实时活动的远程更新使用 [ActivityKit 推送](https://developer.apple.com/documentation/activitykit/starting-and-updating-live-activities-with-activitykit-push-notifications)。
