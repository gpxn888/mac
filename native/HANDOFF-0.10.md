# 掌桌 0.10 预览版

使用 bash native/build.sh 构建 Android 客户端，安装 native/PalmDesk.apk。Mac 需允许录屏和辅助功能。插线授权 ADB 后运行「掌桌原生.command」。高清虚拟屏用于单应用，整屏控制用于跨窗口操作。单指滚动，双指平移，长按右键。远程面板支持文字粘贴、复制选区和快捷键。先点选目标输入框，密码框不支持。

## 网络

插线运行「掌桌网络.command」，在平板连接方式里选局域网。Mac 仅在指定的内网 IPv4 上开放 HTTPS 18996。USB 分发证书指纹及授权，授权最长七天，重启服务需重新插线配对。手机使用 Android Keystore 保护本地连接信息。

异地需自行在 ~/.local/share/palmdesk/relay-host 保存 SSH 目标 user@host，预先验证主机密钥。运行「掌桌异地.command」请求 SSH 反向转发，默认绑定中继回环地址，适合已有私有代理。公网入口需自行配置访问控制及转发，勿公开 USB 端口。请确认 SSH 服务端 GatewayPorts 策略，yes 可能强制全接口监听。停止中继按 Control+C。

## 交接

先运行 python3 test_native_view.py 和 python3 dev/check_live.py。后者创建独立测试窗口，加 --hd 还会临时调整显示器布局。需单独复测各应用的输入焦点、受限窗口、网络切换和异地视频延迟。固定最小窗口尺寸的应用仍可能需要缩放。虚拟屏不会改变应用的布局规则。

## 0.10 验证记录

- python3 dev/check_live.py --editing 在独立 AppKit 测试应用验证双向滚动、鼠标右键、中文粘贴、全选、复制、方向右键和删除。测试会临时使用 Mac 剪贴板。
- 单独运行 python3 dev/check_live.py --hd 验证 1800×2478、2880×1398 视频帧、中文直接写入、删除和窗口归位。
- Android 真机从 USB 切换局域网后打开未预设的测试应用，Mac 端收到了正负滚动事件，输入文本 Test 已回读确认。未逐个验证第三方应用。
- VPS 经临时 SSH 私有套接字转发验证了 TLS 证书及无授权返回 401。未开放公网端口，未验证手机跨公网视频及操作。
