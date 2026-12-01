#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/module-cache
swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path build/module-cache Sources/Motion.swift Sources/Profiles.swift Sources/Session.swift Sources/Pointer.swift Tests/Checks.swift -o build/checks
build/checks
