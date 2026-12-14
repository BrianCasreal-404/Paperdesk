#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=Paperdesk.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
cp Info.plist "$app/"
swiftc -module-cache-path "${TMPDIR:-/tmp}/paperdesk-cache" -swift-version 5 -target arm64-apple-macosx13.0 main.swift -o "$app/MacOS/Paperdesk"
if [ -f Paperdesk.icns ]; then cp Paperdesk.icns "$app/Resources/"; fi
codesign --force --sign - Paperdesk.app
