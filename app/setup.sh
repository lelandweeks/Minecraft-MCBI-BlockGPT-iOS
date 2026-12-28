#!/bin/sh
# Builds the engine framework and generates MCBI.xcodeproj.
# Needs Xcode, Go and XcodeGen. Run it again after any change to the engine.
set -eu
app=$(cd "$(dirname "$0")" && pwd)

cd "$app/../engine"
GOBIN="$PWD/bin" go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind
mkdir -p "$app/Frameworks"
PATH="$PWD/bin:$PATH" gomobile bind -target ios,iossimulator/arm64 -iosversion 18.0 \
	-trimpath -ldflags="-s -w" -o "$app/Frameworks/Lanhost.xcframework" ./lanhost

python3 "$app/licenses.py"

cd "$app"
xcodegen generate
