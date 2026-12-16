#!/bin/bash
set -euo pipefail

root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/perch-tests.XXXXXX")"
trap '/bin/rm -rf -- "$work"' EXIT
mac="$root/macos"
tests="$root/tests"
cache="$work/modules"
swiftc -module-cache-path "$cache" "$mac/GitHubRelease.swift" "$tests/main.swift" -o "$work/downloads"
"$work/downloads" "$work"
swiftc -module-cache-path "$cache" "$mac/Placement.swift" "$tests/head-placement/main.swift" -o "$work/placement"
"$work/placement"
swiftc -module-cache-path "$cache" "$mac/ReviewBridge.swift" "$tests/review-cases/main.swift" -o "$work/reviews"
"$work/reviews"

swiftc -module-cache-path "$cache" "$mac/ChatCore.swift" "$tests/chat-cases/main.swift" -o "$work/chat"
"$work/chat"
