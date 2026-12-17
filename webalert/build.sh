#!/bin/bash
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/opt/go/bin:$PATH"
go build -trimpath -o ../palm-webpush .
