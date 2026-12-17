# 掌桌 iOS 0.22 · 关注窗口与 WebRTC

适用 iOS 16.2 及以上。需要支持实况文本扫描的设备完成首次配对。动态岛显示取决于 iPhone 机型，其他支持实时活动的设备可在锁屏查看。使用同版 Mac 服务。

## 签名安装

[下载可重签的 PalmDesk.ipa](https://github.com/gpxn888/mac/releases/download/v0.22-ios-preview/PalmDesk.ipa)。包含 arm64 主应用和 PalmIsland.appex。发布包使用占位签名，未包含个人证书、配对信息或推送密钥。

1. iPhone 用 USB 连接并信任 Mac，开启「设置 → 隐私与安全性 → 开发者模式」，按系统提示重启确认。
2. 本地账号签名可用 [AltServer](https://faq.altstore.io/release-notes/altserver)。按住 Option 点菜单栏菱形图标，选 Sideload .ipa、设备及安装包。请保留应用扩展，移除扩展将无法显示实时活动。仅在本机登录，不在聊天或仓库里提供密码、验证码或私钥。
3. [个人团队](https://developer.apple.com/support/compare-memberships/)的描述文件通常七天到期。免费签名可尝试窗口控制和本地实时活动，无法提供 APNs 后台推送权限。实际可用能力取决于最终签名和系统授权。

已有付费团队签名材料时，将发布包放到 ios 目录，在钥匙串安装开发证书及私钥，并执行 `bash ios/sign.sh 主应用.mobileprovision 灵动岛.mobileprovision`。两份描述文件须来自同一团队、包含目标设备、匹配同一证书，扩展标识以前者加点开头。主应用启用 Push Notifications。将生成的个人包 ios/PalmDesk-signed.ipa 安装到注册设备。配有 Xcode 和 Go 1.25 的 Mac 可用 `bash ios/build.sh` 重新构建。

## 连接与操作

- 先停止旧服务。局域网使用「掌桌 iOS.command」。已有异地中继时先启动「掌桌异地.command」，再双击「掌桌 iOS.command」。两端连接同一私人 Wi-Fi，在掌桌里扫码并允许本地网络访问。二维码三分钟内单次有效，勿分享。重新生成会替换旧码。
- 已配对后点「异地连接」，先在固定证书的 HTTPS 链路上交换 WebRTC 信令，直连验证通过后切换至 WebRTC 数据通道。无法直连时使用中继。掉线时不自动重放未确认的输入。安卓和 iOS 各保留一份配对，可同时登录。后台监测、登录和刷新列表不会抢走另一端的控制权。主动打开应用或桌面才切换控制权。闲置 30 分钟后，iOS 使用已保存的配对凭据自动续期。输入、点击、审批等操作不会自动重发。
- 0.22 默认尝试把当前 Mac 窗口移到临时高清显示器，并按手机可用区域调整尺寸。返回首页自动还原，右上角铃铛菜单也可恢复原始窗口。横竖屏都会根据窗口最小尺寸再次调整。比例相差较大时默认全览，避免裁掉侧边控件。点“铺满”或“全览”后会记住每个应用的选择。控件仍由 Mac 绘制。
- 点左上角返回或从左边缘右滑会立即显示首页。Mac 在后台恢复窗口原位置，空闲虚拟屏暂留约 18 秒供下次打开复用，其间不会继续传输上一窗口画面。
- 长按可读取的静态文字后点“复制”。长按并拖动可框选，松手后使用原生菜单，还能拖动蓝色端点修改选区。长按输入框粘贴，也可点底部系统粘贴按钮。支持 32 KB 以内的文字，不含图片或文件。实时预览取决于 Mac 控件能否提供文字范围。
- 支持 WebKit 终端的光标输入行，点按已聚焦的输入行可唤起键盘。键盘出现后保持画面缩放，并移到输入位置。
- 首页先显示预览，再按需加载 160 像素图标。控制页直接显示同一应用的原始浮层，点击由 Mac 处理。跨屏窗口可能只显示主窗口，其他进程的遮挡仍会拦截点击。输入框未自动唤起键盘时，点选后可按底部“键盘”尝试向当前焦点输入。网络短暂中断时保留当前页重试，不自动重复点击或输入。
- 首页可搜索、查看运行中的应用、长按请求正常退出。窗口支持点按、滚动、双指缩放和平移、实时输入、长按拖选复制、长按输入框粘贴。
- 在窗口右上角点铃铛，选择「关注当前窗口」。同时关注一个窗口。可在首页菜单取消关注。灵动岛或通知点开后按原窗口定位。通知「已阅」仅更新手机回执，Mac 弹窗仍需单独处理。
- 丢失设备时停止服务，删除 Mac 上的 `~/.local/share/palmdesk/iphone-pair.json` 后重启。手机移除配对只清除本机凭据。

## 个人签名的锁屏提醒

iOS 16.4 及以上可用 [Web Push](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/)，无需 Apple 开发者推送密钥。Mac 需用 Go 1.24 或更新版构建 webalert 组件。启动时自动尝试编译，也可运行 `bash webalert/build.sh`。保持 Mac 联网、服务运行并唤醒。

1. 在 Safari 打开 [掌桌提醒](https://gpxn888.github.io/mac/)，点分享 → 添加到主屏幕，保持「作为网页 App 打开」开启。
2. 打开已配对的掌桌，在首页「··· → 后台提醒」复制 Mac 绑定码。从主屏幕打开掌桌提醒，粘贴绑定码，允许通知，复制回执。
3. 回到掌桌的后台提醒页，点「粘贴回执并发送测试通知」。收到后在目标窗口右上角选择「关注当前窗口」。查看 Apple 接受状态和实际到达情况。点网页通知后可用「返回掌桌」定位窗口。

默认仅发送状态，可在绑定时选择原文预览。回执仅保留在本机和 Mac 的私有目录，由掌桌加密链路传回 Mac，无需发给任何人。网页只托管静态代码，Mac 使用 VAPID 和 aes128gcm 直送 Apple Web Push。Mac 重新配对后旧订阅失效。绑定网页提醒时优先走此通道，解除绑定后再登记原生 APNs。网页推送无法更新灵动岛或绕过勿扰模式。窗口状态来自 Mac 辅助功能，内容可能截断、延迟或无法识别。

## 原生后台推送

[Apple 能力说明](https://developer.apple.com/help/account/reference/supported-capabilities-ios/) · [ActivityKit 推送](https://developer.apple.com/documentation/activitykit/starting-and-updating-live-activities-with-activitykit-push-notifications)

后台通知和灵动岛远程更新需要带 aps-environment 的签名及苹果推送密钥。仅在 Mac 的 `~/.local/share/palmdesk/` 中保存 apns.p8 和 apns.json，权限设为 600，切勿放进项目或 IPA。配置结构如下。

```json
{"team":"团队ID","keyID":"密钥ID","bundle":"签名后的主应用标识","environment":"sandbox"}
```

开发环境使用 sandbox，生产环境用 production，须与描述文件匹配。重启 Mac 服务后在手机上重新关注，允许通知和实时活动。未配置时仅支持前台状态更新。关注开启后，Mac 会通过 APNs 发送窗口名、状态、最多 280 字的可访问原文及相关弹窗或系统提示，可能包含敏感信息。无需提醒时请取消关注。系统可能限制更新频率，网络或设备策略会影响送达。

关注登记在 Mac 内存中保留最多 8 小时。Mac 重启后需重新连接。锁屏不持续传输桌面视频。可运行 `python3 -m unittest test_push test_ios test_remote test_native_view test_relay` 和 `python3 dev/check_ios.py --rtc` 验证，后者需要 Go、已编译的 Mac 组件和辅助功能、屏幕录制授权。
