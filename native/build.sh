#!/bin/bash
set -eu
cd "$(dirname "$0")"
if [[ -z "${JAVA_HOME:-}" ]]; then
 if [[ -x "$HOME/opt/jdk-21/Contents/Home/bin/javac" ]]; then JAVA_HOME="$HOME/opt/jdk-21/Contents/Home"
 else JAVA_HOME="$(/usr/libexec/java_home -v 21)"; fi
fi
export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"; tools="$sdk/build-tools/35.0.0"; jar="$sdk/platforms/android-35/android.jar"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/classes"
"$tools/aapt2" compile --dir res -o "$tmp/res.zip"
"$tools/aapt2" link -o "$tmp/main.apk" -I "$jar" --manifest AndroidManifest.xml "$tmp/res.zip"
javac -encoding UTF-8 -source 8 -target 8 -Xlint:-options -classpath "$jar" -d "$tmp/classes" Main.java WindowView.java Transport.java Peer.java InputLink.java Monitor.java WatchService.java Dashboard.java TextTools.java
"$tools/d8" --min-api 26 --lib "$jar" --output "$tmp" "$tmp"/classes/local/palmdesk/client/*.class
mkdir -p "$tmp/lib/arm64-v8a"
../peer/build.sh android "$tmp/lib/arm64-v8a/libpalmlink.so"
mkdir -p "$tmp/assets"
../peer/notices.sh > "$tmp/assets/NOTICES.txt"
(cd "$tmp"; zip -q main.apk classes.dex assets/NOTICES.txt lib/arm64-v8a/libpalmlink.so)
"$tools/zipalign" -f 4 "$tmp/main.apk" "$tmp/aligned.apk"
key="$HOME/.local/share/palmdesk/key.p12"
umask 077
mkdir -p "$(dirname "$key")"
if [[ ! -f "$key" ]];then
 openssl rand -hex 32 > "$key.pass"
 keytool -genkeypair -keystore "$key" -storepass:file "$key.pass" -alias palm -keyalg RSA -keysize 2048 -validity 10000 -dname CN=PalmDesk -noprompt
fi
"$tools/apksigner" sign --ks "$key" --ks-pass "file:$key.pass" --out PalmDesk.apk "$tmp/aligned.apk"
"$tools/apksigner" verify PalmDesk.apk
