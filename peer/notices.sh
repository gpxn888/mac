#!/bin/bash
set -eu
cd "$(dirname "$0")"
export PATH="$HOME/opt/go/bin:$PATH"
echo 'Go runtime'
cat "$(go env GOROOT)/LICENSE"
CGO_ENABLED=0 GOOS=android GOARCH=arm64 go list -deps -f '{{if .Module}}{{if and .Module.Version (not .Module.Replace)}}{{.Module.Path}} {{.Module.Version}} {{.Module.Dir}}{{end}}{{end}}' . |
LC_ALL=C sort -u | while read -r name version dir; do
 [[ -n "$version" ]] || continue
 printf '\n%s %s\n' "$name" "$version"
 cat "$dir/LICENSE"
done
