# 掌桌功能复用审查

以 0.42 源码为基线。审查范围包括 Mac 服务、iOS、Android、网页控制端、网页提醒、连接助手和构建脚本。下列候选项目均未直接引入。现有 [iOS 对照记录](ios/OPEN_SOURCE_NOTES.md) 可追溯触控板移植与画中画设计来源。

## 本轮已经改动

- [peer/main.go](peer/main.go) 和 [peer/mobile.go](peer/mobile.go) 原来分别设置同一套 Pion ICE 参数和就绪通道。现在共用 newPeer 和 readyChannel。命令行助手也要在成功取得数据通道后才报告就绪。继续分开管理 iOS 进程内资源与独立进程退出。没有改变线路优先级、超时或配对协议。
- [peer/notices.sh](peer/notices.sh) 原来固定按 Android 枚举模块，iOS 也使用该结果。改为按目标平台和构建标签枚举，Mac 打包同时纳入 peer 和 webalert 的声明。依赖来自本次构建的模块清单，使用旧助手二进制时应先按相同源码重建。保留 Guacamole 声明。
- [Mapping.swift](Mapping.swift) 支持设置 PALM_MAP_RIGHT=1 将测试窗口移到右边。原位置部分点由 AssistiveControl 接收，生产代码拒绝了点击。只移动测试窗口，保留前台命中校验。

## 先解决用户能感受到的问题

|顺序|现有证据和复用选择|如何判断迁移有效|
|---|---|---|
|1 任务提醒|[Watch.swift](Watch.swift) 从界面和终端推断状态。[ios_push.py](ios_push.py) 与 [WatchState.swift](ios/WatchState.swift) 又各自推断 busy → idle 为完成。先共用事件样例，再让 Mac 产生唯一的事件编号、状态和来源。可配置的 CLI 优先对接 [Claude Code hooks](https://code.claude.com/docs/en/hooks) 和 [Codex hooks](https://developers.openai.com/codex/hooks/)。仅订阅事件，不参与批准。|先验证 Cage 会话是否运行在可接入的环境，远程会话、ChatGPT 桌面版和 DeepSeek 不假定有这些接口。按会话和窗口匹配，无法确定来源时不猜。测试同应用双窗口、重复事件、待回答与结束同时出现、暂停输出和任务失败。Stop 只代表一轮结束。|
|2 真实弹窗|[Watch.swift](Watch.swift) 扫描 AX 树，[popup_alerts.py](popup_alerts.py) 又按按钮文字过滤。优先使用系统 AXObserver，参考 [AXSwift Observer](https://github.com/tmandry/AXSwift/blob/main/Sources/Observer.swift) 处理观察者生命周期。事件触发后只检查相关窗口，失效时低频补扫。共享文件面板与授权判定样例。|用原生打开、另存为、替换、系统授权、普通横幅和无障碍不可用六类样例验证。不能仅凭「打开／取消」判定文件面板。记录漏报、误报和出现到手机显示的耗时。|
|3 授权和登录|[mac/Host.swift](mac/Host.swift)、[mac/hostctl.py](mac/hostctl.py) 和 [login_service.py](login_service.py) 同时支持应用和脚本启动。先固定分发签名身份，再为支持的 macOS 评估 [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)。|签名稳定和登录启动分开验证。连续两次更新后实测采集与输入，登录后只启动一个服务。保留旧启动项迁移与回退，不能用重置权限充当正常更新流程。|
|4 USB|[cable.py](cable.py) 手写 usbmuxd 帧、设备枚举和连接，失败后周期重试。先验证 [libusbmuxd 的设备事件与连接 API](https://github.com/libimobiledevice/libusbmuxd/blob/master/include/usbmuxd.h)，核对动态库分发许可。保留 [手机侧反向连接](peer/cable.go) 和配对 TLS。|无拔线 USB → LAN → USB 连续 30 轮，再测锁屏、睡眠、重新插入与多设备。记录恢复时间和旧连接残留。设备可枚举与实际可握手分开统计。|
|5 异地连接|[relay.py](relay.py) 已使用 OpenSSH，另把 [自写 IPv4 STUN 响应器](stun_binding.py) 发到远端。可管理服务器先试 [coturn](https://github.com/coturn/coturn) 提供 STUN，并单独测试带认证的 TURN。不会自动替换 SSH 信令或 TLS 中继。|对照同网、跨网、UDP 受限、IPv6、网络切换。记录实际候选对、直连率与回退耗时。当前 Pion 配置仅 UDP4，接 TURN 前明确中继选择及流量成本，不能把中继标成直连。|
|6 画面延迟|[Stream.swift](Stream.swift) 已采用 [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit) 与 VideoToolbox。[peer/main.go](peer/main.go) 通过可靠数据通道搬运 TLS 字节。先用已有 [Pion 媒体轨示例](https://github.com/pion/webrtc/blob/main/examples/play-from-disk/main.go) 对比独立视频轨，保留控制与文件通道。|对比首个可操作实时帧、返回窗口、静态清晰度、弱网触控响应和关键帧恢复的中位数及 P95。缓存预览单列。媒体轨必须与已认证会话绑定，不能丢掉现有身份校验。|
|7 大文件|[Transfer.swift](ios/Transfer.swift) 与 [transfers.py](transfers.py) 用 JSON、Base64、顺序偏移及摘要。优先测同一 TLS 会话的二进制分块，有跨连接续传需求再比较 [TUSKit](https://github.com/tus/TUSKit) 和 [tusd](https://github.com/tus/tusd)。|比较大视频传输时的峰值内存、断点恢复和操作延迟。保留路径检查、配额、清理、批量剪贴板与原输入框校验。上传协议不能代替粘贴语义。|

## 其他功能的复用边界

|功能|现有实现与决定|
|---|---|
|实时活动、原生推送、网页提醒|[Follow.swift](ios/Follow.swift) 和 [Island.swift](ios/Island/Island.swift) 用 ActivityKit 与 WidgetKit，网页已用 [webpush-go](https://github.com/SherClockHolmes/webpush-go)。[Push.swift](Push.swift) 自行组织令牌、请求和响应，可对照 [apns2](https://github.com/sideshow/apns2)。首先验证签名、活动令牌和服务端 APNs 配置，再做锁屏实测。换库无法补齐 [Apple 实时活动推送条件](https://developer.apple.com/documentation/activitykit/starting-and-updating-live-activities-with-activitykit-push-notifications)。|
|系统小窗、预览、图标|[Floating.swift](ios/Floating.swift) 已用 [系统画中画](https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller)。[FrameMemory.swift](ios/FrameMemory.swift) 有帧预算和过期，和应用图标缓存生命周期不同。继续使用系统能力，测低内存、换配对和前后台切换，不为缓存引入整套视频框架。|
|触控、缩放、文本、剪贴板|[Touchpad.swift](ios/Touchpad.swift) 已移植 Guacamole 部分算法。保留 UIKit、AppKit 和输入法组合文本逻辑。[Bridge.swift](Bridge.swift) 的进程、坐标、密码框和焦点保护必须保留。iOS、Android、网页共用坐标与输入回放样例，分别适配各自的手势和输入法。|
|窗口模式和全屏|[Display.m](Display.m) 动态查找 CGVirtualDisplay 相关类，是系统兼容风险。隔离在可选助手，验证不可用时能回原窗口、恢复原布局。整套远程桌面替换需要证明能保留单窗口高清适配。|
|配对、局域网、服务|[Link.swift](ios/Link.swift) 复用 URLSession 和钥匙串，[ios_pair.py](ios_pair.py) 复用 [Pairing](relay.py)。[server.py](server.py) 同时处理多端路由、认证与资源生命周期。先拆分职责和版本协商，再决定是否需要替换 HTTP 框架。不要合并不同端的信任范围。|
|Android 和浏览器|[native/Main.java](native/Main.java)、[native/Monitor.java](native/Monitor.java)、[viewer.js](viewer.js) 使用各自平台的输入、通知和显示机制。统一协议、错误码与回归样例。网页控制端与 [网页通知 Service Worker](docs/sw.js) 职责不同，关闭网页提醒不应移除网页控制。|
|测试与发布|两份浏览器测试依赖特定目录的 Playwright，后续用项目锁定的测试依赖。iOS CI 已有构建工作流，可加入 Go 测试、跨端事件样例与安装包声明检查。真实授权、锁屏、USB 拔插与跨网场景仍需设备验证。|

每项迁移先在原路径记录基线，再通过可关闭的独立适配器对照。没有收益、丢功能或新增不必要的外部服务时，保留原路径。仅记录耗时、结果和匿名事件编号，不采集窗口正文、文件名或令牌。
