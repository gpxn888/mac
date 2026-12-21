#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/opt/go/bin:$PATH"
echo 'Go runtime'
cat "$(go env GOROOT)/LICENSE"
modules() {
 go list -deps -f '{{if .Module}}{{if and .Module.Version (not .Module.Replace)}}{{.Module.Path}} {{.Module.Version}} {{.Module.Dir}}{{end}}{{end}}' "$@" .
}
collect() {
 case "${1:-android}" in
  android) CGO_ENABLED=0 GOOS=android GOARCH=arm64 modules ;;
  ios) CGO_ENABLED=1 GOOS=ios GOARCH=arm64 modules -tags palmios ;;
  mac) CGO_ENABLED=0 modules
       (cd ../webalert && modules) ;;
  *) echo "Unknown notices target" >&2; return 1 ;;
 esac
}
collect "$@" |
LC_ALL=C sort -u | while read -r name version dir; do
 [[ -n "$version" ]] || continue
 printf '\n%s %s\n' "$name" "$version"
 cat "$dir/LICENSE"
done
