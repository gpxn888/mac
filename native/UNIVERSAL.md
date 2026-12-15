# 掌桌技术选型 · 后来安装的 Mac 应用怎样直接使用

2026-12-15 · 调研和独立探测结果，尚未替换 0.6。

**建议保留掌桌的应用入口、配对和弹窗处理，改用真实应用窗口作为默认内容。** 先让 Mac 按设备尺寸重新布局并以高分辨率渲染。触控困难时，手机接管输入、导航、局部阅读、上下文菜单等少量通用交互。用户从手机打开的是 Mac 上同一份应用、同一份文档和同一项正在进行的任务。即使没有任何专用插件，也应能够进入窗口、定位目标、操作、返回和退出。

这条路线牺牲了所有页面都长得像 Android 的承诺。它优先保证内容准确、可读、可操作、更新后还有通路。对于没有公开结构且不允许捕获的窗口，给出原因并留在 Mac 上操作。

## 1. 为什么现有方案越做越累

0.6 在 native_view.py 里把控件推断成聊天、表单、网页和文档，再由 Main.java 重建。开发者改变控件树、语言、标题、菜单层级、虚拟列表或自绘方式都可能改变含义。即使按钮名字全对，文字顺序、拖拽、选区、画布和输入状态也可能不对。每增加一类界面，都要处理它和已有推断规则的冲突。

旧浏览器版走另一个极端。Bridge.swift 的 captureWindow 和 windowFrame 用单次采集、JPEG 及 Base64，viewer.js 循环请求。采集长边最多 2400 像素，倍率最多 2。一次请求还要等待采集、编码、传输、解码及轮询延迟。这对滚动、输入反馈和小字都不理想。此处描述早期浏览器模式，0.6 Android 控件模式不传窗口图片。

## 2. 本机实测

- Android 设备报告 1800×2880、400 dpi，按 Android 密度换算可用逻辑空间上限约为 720×1152 dp，实际还要扣除栏和键盘。390 只是用于手机竖屏压力测试的 Mac 窗口目标宽度。Mac 点与 Android dp 并无固有的一对一映射。
- 本机 Mac 显示器为 1920×1080、1×。ScreenCaptureKit 对抽查的 6 个窗口都报告 1.0 像素/点。提高编码输出宽度不能保证源窗口增加字形细节。
- 14 个普通应用各取第一个符合条件的窗口，13 个超过 390 点宽，12 个报告尺寸可写。样本会随前台状态变化，不能据此估算所有软件兼容率。
- 对下列运行中的窗口做尺寸试验。可调整的三个窗口均已核对恢复原位置与大小。没有启动聊天任务或修改文档。

| 应用 | 初始窗口（点） | 请求 720×760 后 | 请求 390×760 后 |
|---|---|---|---|
| 计算器 | 230×408 | 不支持改变大小 | 不支持改变大小 |
| 时钟 | 1024×768 | 720×760 | 690×760 |
| DeepSeek Harness | 1280×820 | 720×760 | 520×760 |
| Cage | 1280×882 | 820×760 | 820×760 |

以 Cage 为例，把 820 点宽的窗口全塞进 390 dp，14 点文字只剩约 6.7 dp 的几何高度。即使传无损图也太小。若只显示 390 点宽的任务区域，几何高度能保留到约 14 dp。增加 HiDPI 解决字形细节，选择视口解决字的尺寸。两步需同时做。

辅助功能抽样时，DeepSeek、ChatGPT 和 Cage 分别读取 204、659、74 个节点，其中常见按钮/链接等候选控件分别为 46、155、37 个，带标题、说明或帮助文字的分别为 44、153、35 个。适合作为触控提示，但有名字不代表能正确操作。抽查时微信和设置没有运行，ego lite 无可读首窗，未补造数据。

## 3. 可复用方案

| 路线和证据 | 适用性 | 取舍 |
|---|---|---|
| [Sill](https://github.com/Saffsanity/sill) | 最贴近。选择单窗、按字号调整真实窗口、移到设备匹配的虚拟屏、退出还原，HEVC 与触控回传 | 优先参考 Mac 侧和恢复逻辑。客户端面向 iOS/iPadOS。作者说明虚拟屏依赖私有 API，失效时可在原屏串流。仓库标注 Apache-2.0 |
| [Diyplay](https://github.com/Coraia/diyplay)、[OpenDisplay](https://github.com/mmmeon/opd) | 前者有 720×1560 竖屏与 2× 渲染案例，后者有旋转与设备像素匹配 | 参考 HiDPI 模式和旋转。掌桌默认不改用户主屏分辨率，独立虚拟屏也不等于独立登录会话 |
| [macrdp](https://github.com/clintcan/macrdp)、[Lumina](https://github.com/jayl-dev/Lumina) | 虚拟桌面、硬件视频编码、远程输入。可用现成客户端做整桌体验基线 | 适合整桌、横屏、复杂软件。跨应用隐私与单窗导航仍需另做。Lumina 标注 GPL-3.0 |
| [另一同名项目 Abreto/palmdesk](https://github.com/Abreto/palmdesk) | 单窗远程操作与独立会话阅读并存 | 参考分层思路。日志阅读不能替代对任意应用的操作 |
| [Sinter](https://github.com/oscarlab/sinter) | 基于辅助功能跨系统代理控件，最接近当前重建思路 | 仍取决于来源语义。项目列出支持的应用，有独立许可条件。保留通用辅助功能，不继续追求逐页重建 |
| [Chrome 内容脚本](https://developer.chrome.com/docs/extensions/develop/concepts/content-scripts)、[rrweb](https://github.com/rrweb-io/rrweb) | 有授权的网页可做响应式处理或结构回放 | 无法统一覆盖原生 AppKit、游戏、受限网页和所有嵌入式 WebView。回放本身也没有真实输入通路 |
| 视觉模型实时重画、OCR 识别 | 可帮助寻找陌生图标、识别文字 | 不作为每帧必经路径。延迟、误识别、隐私和原生状态不同步都会带来成本。优先按需在本机执行 |

没有在本机安装这些项目或接入其网络。表中能力来自上游文档，未经本机端到端验证。源码复用前需要按选定版本核对依赖和许可。

## 4. 同一条默认路径，应用名不参与布局

1. **启动和定位。** 枚举普通应用，启动后绑定进程和窗口。记录原屏幕、位置、大小。以真实窗口编号、进程和会话代数确认目标。窗口重建或当前文档变化时重新绑定，丢弃旧输入。
2. **先让应用自己排版。** 根据设备安全区、字号和方向请求尺寸，等布局稳定后读回真实边界。尊重 [NSWindow 最小内容尺寸](https://developer.apple.com/documentation/appkit/nswindow/contentminsize)。固定小窗可居中显示，保留舒适点击尺寸。键盘弹出时移动手机视口，避免反复改变 Mac 窗口大小。
3. **优先高清源。** 把可移动的选中窗口移入独立 HiDPI 画面，建议先测 2×。逻辑宽度从可用面积和目标字号推导，物理像素由源倍率和解码能力决定。720×1152 点在 2× 下是 1440×2304，低于本平板原始分辨率，不能宣称像素一一对应。核对实际倍率，失败时保留原屏单窗功能。虚拟屏模块可整体关闭。
4. **按任务看区域。** 可读时显示整窗。过宽时利用分隔条、滚动容器、当前焦点和鼠标命中区域定位正文。侧滑临时看左栏，点选后回到正文，长按显示精确指针；随时双指缩到总览。若区域边界不可靠，保留连续拖动、定位小地图和手动固定区域。拖拽和绘图期间冻结视口。避免按窗口截图猜测并重排控件。
5. **双路传输。** 画面使用 [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos) 持续采集，VideoToolbox 编码，在 Android 用 [MediaCodec](https://developer.android.com/reference/android/media/MediaCodec.html) 解码。USB 先行，根据两端能力选 H.264 或 HEVC。优先最新帧。静止后可用 [dirtyRects](https://developer.apple.com/documentation/screencapturekit/scstreamframeinfo/dirtyrects) 辅助补发清晰文字块，校验帧号再叠加。控制消息与画面独立排队，避免拖慢点击和审批。
6. **语义层做辅助。** [AXObserver](https://developer.apple.com/documentation/applicationservices/1462089-axobserveraddnotification) 订阅焦点、弹窗、位置变化，不支持时低频复核。输入法、选择复制、菜单、标准弹窗保留手机控件。点击优先走可验证的 AX 动作，否则按实际视口映射坐标，验证目标没有被遮挡。无障碍接口缺失时仍能操作可见窗口。
7. **多窗口和弹窗。** 维护选中窗口与表单、弹出层、独立对话框的关联。单窗流可能漏掉独立菜单或文件选择器。只对确认归属的子窗口切换或合成，无法确认时提示改在 Mac 处理，不能静默扩大到整个桌面。拒绝、允许和危险操作必须由人选择。过期审批不得重放。
8. **退出和异常。** 手机断连、切换应用、Mac 进程重启都触发还原。先移回可见显示器，再销毁虚拟屏。用户在 Mac 手动移动过的窗口优先保留用户的位置。没有虚拟屏时可继续单窗工作。虚拟屏不会消除前台焦点和鼠标竞争，也不解决锁屏、睡眠或受保护内容。无实体显示器需另测冷启动、登录和唤醒。

## 5. 降低维护成本的验收办法

先用同一个真实窗口比较 0.6、原屏连续单窗、HiDPI 单窗和 HiDPI 加区域导航。使用相同文档、字号、任务和 USB 连接，录制不含私人内容的合成页面。测试时应记录失败案例，不能以节点数量代替完成任务。

- 第一阶段只做单窗和恢复，先在平板验证输入、滚动、拖动、缩放、弹窗、窗口关闭与断线。再加入虚拟显示，比较 1× / 2× 下的小字与 CPU/GPU 开销。
- 第二阶段做区域导航和手机输入。用 390 dp 手机与 720 dp 平板，覆盖原生、Electron、WebView、固定窗口、自绘画布、多窗文档。冻结版本后再临时安装或选择至少 5 个此前没有参与设计的应用，测试期间不许增加应用名分支。
- 建议门槛，尚未达成或测量。至少 90% 的约定任务无专用代码完成，USB 点击到画面变化的 P95 低于 150 ms，普通操作无需反复捏合，错误窗口点击和错误批准为零，连续 20 次断连恢复无窗口遗失。按应用分别报告，受保护界面单列。
- 第三阶段只在通用路径可用后增加可选接口。新应用缺少接口时，用户仍能按第一阶段方式操作。后续维护集中到捕获、编码、窗口生命周期、输入和导航五类系统能力。

## 6. AI 与浏览器的附加价值

[DS Harness Remote](https://github.com/liguobao/ds-harness-remote) 有桌面插件和 Android 客户端，适合研究复用会话。其 [Codex 技术说明](https://github.com/liguobao/ds-harness-remote/blob/main/docs/codex-remote.md) 记录了线程写入占用风险。另起一个客户端不能保证拿到桌面当前写入权。该项目还包含默认启用的远程终端能力，不宜整套引入。

本机以临时空目录启动 CLI 做握手，无提示词、无真实会话操作。DeepSeek Harness 0.2.0-rc.2 的 ACP 声明 list、resume、close，没有声明 loadSession。[上游 ACP 文档](https://github.com/deepseek-ai/deepseek-harness/blob/master/packages/acp/acp/README.md) 将恢复限定在非活动会话。Codex CLI 0.178.0-alpha.5 的 initialize 和 thread/list 成功。[App Server](https://developers.openai.com/codex/app-server/) 支持实时事件与审批，本次未验证附着现有桌面实例。[Cage 文档](https://github.com/Lee-xeo/Claude-Cage/blob/main/docs/guide/index.md) 描述了自带的手机接续功能。本机 ego lite 的脚本字典提供窗口和标签操作。以上都只能作为加速入口。

## 7. 复查方式

在项目根目录运行。前三个 Swift 探测工具只输出元数据。窗口与辅助功能探测需要相应系统权限。

- `swift dev/window_fit.swift` 默认只统计首窗。**指定 bundle ID 会临时调整对应程序的窗口并尝试恢复**，只用于可中断的测试窗口，例如 `swift dev/window_fit.swift com.apple.clock`。
- `swift dev/ax_sample.swift com.apple.clock` 统计有限深度下的控件角色与命名数量。
- `swiftc dev/source_scale.swift -o /tmp/palm-scale && /tmp/palm-scale com.apple.clock` 查询可见窗口采集倍率，不获取图像。
- `python3 dev/probe_protocols.py` 调用本机已安装的 dsh 和 codex，临时重定向配置目录。只用于可选的 AI 协议研究。
