# 远控方案对照与改进顺序

全屏桌面采用 [Apache Guacamole 1.6.0 的 Mouse.Touchpad](https://github.com/apache/guacamole-client/blob/1.6.0/guacamole-common-js/src/main/webapp/modules/Mouse.js)。Swift 移植见 Touchpad.swift 与 DesktopPad.swift，保留按累计移动速度加速、位置限幅、双指滚轮阈值和双指右键。UIKit 识别手势，增加速度上限、缩放坐标映射与松手提交拖拽。保留掌桌的 ScreenCaptureKit、VideoToolbox 和 Pion 传输。许可与声明在 ThirdParty/Guacamole，构建时合入应用的 NOTICES.txt。

| 项目 | 源码里值得参考的地方 | 掌桌如何使用 |
| --- | --- | --- |
| [LiveKit Swift](https://github.com/livekit/client-sdk-swift/blob/main/Sources/LiveKit/Views/SampleBufferVideoRenderer.swift) 和 [PiP 示例](https://github.com/livekit-examples/swift-example-collection/tree/main/minimal-pip) | 把视频显示与业务界面分开维护 | 保留一个持续存在的视频视图，在显示层挂到窗口时准备系统画中画。掌桌直接使用已编码帧。 |
| [Pipify](https://github.com/getsidetrack/swiftui-pipify/blob/main/Sources/PipifyController.swift) | 控制器的初始化、播放委托与音频会话管理 | 准备与启动分开，等待系统可播放状态，记录启动结果。画中画仅用于观看。 |
| [PeerTalk](https://github.com/rsms/peertalk/blob/master/peertalk/PTUSBHub.m) | Mac 经 usbmuxd 连接 iOS 监听端口 | 只选择 USB 类型的设备，iPhone 仅监听回环，由 Mac 建立反向通道。继续验证原有配对凭据与 TLS 证书。 |
| [Moonlight iOS](https://github.com/moonlight-stream/moonlight-ios/blob/master/Limelight/Stream/VideoDecoderRenderer.m) | 按屏幕刷新节奏安排解码与帧提交，等待关键帧再显示 | 后续对比当前直接入队的延迟。丢弃旧帧时必须维持 H.264 参考链或主动请求关键帧。 |
| [RustDesk](https://github.com/rustdesk/rustdesk/blob/master/flutter/lib/mobile/pages/remote_page.dart) | 将移动键盘、焦点和触控操作分开处理 | 继续校验 Mac 输入焦点，已在原有触控板基础上补全右键、拖放与键盘快捷键。 |

## 0.48 复盘与复用

| 场景 | 复用与取舍 | 验证 |
| --- | --- | --- |
| 触控板放大 | 移植 [Guacamole 1.6.0 guacClient.js](https://github.com/apache/guacamole-client/blob/1.6.0/guacamole/src/main/frontend/src/app/client/directives/guacClient.js) 的 scrollToMouse 及缩放中心映射到 Viewport。以 UIKit 点替代浏览器像素，为箭头留出边距，画面小于视口的轴保持居中。 | CheckViewport 检查边缘、偏移、横竖屏和缩放锚点。真机 PalmDeskReview 在 4 倍缩放时检查指针可见性。 |
| 直接触摸 | 移植 Mouse.Touchscreen 的长按与移动距离判定，沿用 Mouse.Touchpad 的加速和双指滚轮，复用 PalmDesk 原有坐标校验、输入合并和完整拖放命令。浏览器按下后保持的鼠标状态在网络中断时可能无法释放，仍采用松手提交。 | CheckTouchpad、CheckPendingInput 检查限幅、精细速度、横纵滚轮及指令隔离。声明随 IPA 的 NOTICES.txt 分发。 |
| 灵动岛 | 对照 [SwiftPizza 的活动观察流程](https://github.com/1998code/iOS16-Live-Activities/blob/07e4d29743e8a1b1399a18a66ca6aa3bdf175172/iOS16-Live-Activities/ContentView.swift) 和 [Apple ActivityKit](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)。SwiftPizza 仅作设计参考，未引入源码、保活策略或依赖。直接使用系统 activities、activityStateUpdates 和 pushTokenUpdates，按活动 ID 管理任务。关闭活动保留关注，过时内容改为显示待更新。 | PalmDeskReview 使用临时关注和本地活动，连续添加 50 次，检查已阅、新事件、关闭、重开和取消。诊断模式跳过服务端登记与关注列表保存。 |
| 关注身份 | 复用 WatchedWindow、RunningSlot 和 Mac 的原子注册。一个应用只保留一个目标，窗口身份仍用应用、进程、窗口三元组校验。替换时更换路由，防止旧提醒误达新窗口。Mac 对声明 onePerApp 的客户端额外校验，旧客户端继续使用原协议。 | CheckWatchState 测试旧列表合并、切换进程、到期、跨主机和重复事件。test_push 同时覆盖新旧协议。 |

桌面快捷键沿用 Bridge.swift 已有的输入和调度中心命令。未更改 Mac 可执行文件签名、配对凭据、密码框限制或远端传输协议。0.48 可直接连接 0.45 Mac 服务，应用去重由手机执行。服务端附加校验随下次 Mac 构建生效。

## 推荐的下一轮实验

1. **先量化延迟和清晰度。** 按线路显示握手耗时、往返时间、实际帧率、分辨率、待解码帧数和触控响应时间。只保留汇总数据。对比局域网、USB、P2P、中继的中位数和第 95 百分位。
2. **分开处理交互与静止画面。** 滚动或拖动时减少排队，停止后补发高质量帧。用相同文本窗口对比小字边缘和触控延迟。优先保证输入和视频畅通，大文件上传按队列压力限速。
3. **改善精细操作。** 进一步评估修饰键和拖拽锁定，验证断线绝不会遗留按键或鼠标按下状态。
4. **再评估传输架构。** 当前 WebRTC 使用数据通道承载 TLS。可用相同网络条件比较独立视频轨与控制通道，测量丢包时的卡顿和恢复时间后再决定是否切换。

网页推送受 [WebKit 的主屏幕网页应用机制](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/) 和 [openWindow 的用户激活条件](https://developer.mozilla.org/en-US/docs/Web/API/Clients/openWindow) 约束。网页入口保留明确的手动跳转，原生通知直接在应用内解析编号。系统实时活动的远程更新使用 [ActivityKit 推送](https://developer.apple.com/documentation/activitykit/starting-and-updating-live-activities-with-activitykit-push-notifications)。

## 0.48 构建 58 验证记录

- Swift 独立检查覆盖 WatchState、Touchpad、Viewport、PendingInput。Python 单元测试 89 项通过。隔离的 dev/check_ios.py 使用临时文本应用，验证视频、横竖屏输入框点击、键盘与安全焦点、进入桌面及返回时撤销桌面流。
- USB 真机运行 PalmDeskCheck PalmDeskReview。临时模型连续调用 50 次关注，只有一条关注和一个活动。问题已阅后同一事件未再次提醒，新事件正常提示。关闭活动保留关注，重开和取消后活动及监听任务均正确清理。桌面视频为 1920 × 1080，4 倍下触控板保持可用，检查指针到达边缘、切换直接触摸、还原与返回原窗口。测试只移动本地指针，不向真实桌面发送点击。
- PalmDeskCheck PalmDeskLayout 检查两个横屏方向和竖屏，验证从通知打开后回首页能恢复该线路的画质。构建 57 暴露了保留视频时未恢复临时档位的缺陷，构建 58 已通过复测。
- 本轮没有验证公网 APNs、锁屏远程送达、双物理显示器切换或所有手势的手动体感。活动测试验证生命周期，不等于系统一定在灵动岛展示每条活动。首次开启窗口的清晰度仍需要在原先出现模糊的应用里对照。
