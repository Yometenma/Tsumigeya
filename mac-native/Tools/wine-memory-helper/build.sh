#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
OUT="../../Sources/TsumigeyaCore/Resources/Wine/tsmg-memhelper.exe"
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w -H=windowsgui" -o "$OUT" .
ls -lh "$OUT"
