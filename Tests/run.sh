#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
build=$(mktemp -d "${TMPDIR:-/tmp}/paperdesk-check.XXXXXXXX")
trap 'rm -f "$build/main.swift" "$build/ReaderTests"; rmdir "$build"' EXIT

# Load the same application code without entering the permanent run loop.
sed '/^app.run()$/d' main.swift > "$build/main.swift"
cat Tests/ReaderTests.swift >> "$build/main.swift"
swiftc -swift-version 5 -module-cache-path "${TMPDIR:-/tmp}/paperdesk-cache" \
  "$build/main.swift" -o "$build/ReaderTests"
"$build/ReaderTests"
