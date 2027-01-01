#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
python3 Tests/fixture.py "$root" &
fixture=$!
trap 'kill "$fixture" 2>/dev/null || true; wait "$fixture" 2>/dev/null || true; rm -rf "$root"' EXIT
swiftc -swift-version 5 -warnings-as-errors Sources/Transfer.swift Sources/Media.swift Tests/MediaTests.swift Tests/main.swift -o "$root/test"
"$root/test" "$root"
