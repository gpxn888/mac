#!/bin/zsh
cd "${0:A:h}"
export PATH="$HOME/Library/Android/sdk/platform-tools:$PATH"
[[ -x bridge && bridge -nt Bridge.swift ]] || swiftc Bridge.swift -o bridge || exit 1
[[ -x stream && stream -nt Stream.swift ]] || swiftc Stream.swift -o stream || exit 1
[[ -x display && display -nt Display.m ]] || clang -fobjc-arc -framework Cocoa -framework ApplicationServices Display.m -o display || exit 1
[[ -x watcher && watcher -nt Watch.swift ]] || swiftc Watch.swift -o watcher || exit 1
[[ -x palm-push && palm-push -nt Push.swift ]] || swiftc Push.swift -o palm-push || exit 1
[[ -x palm-webpush && palm-webpush -nt webalert/main.go ]] || bash webalert/build.sh || echo '网页推送组件未能编译，请检查 Go 安装'
exec /usr/bin/python3 server.py --native "$@"
