#!/bin/bash
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/opt/go/bin:$PATH"
export CGO_ENABLED=0
if [[ "$1" == android ]]; then
 GOOS=android GOARCH=arm64 go build -trimpath -ldflags="-s -w" -o "$2" .
else
 go build -trimpath -ldflags="-s -w" -o ../palm-peer .
fi
