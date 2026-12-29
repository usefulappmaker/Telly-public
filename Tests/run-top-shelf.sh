#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
shelf_test_dir="$(mktemp -d)"
trap 'rm -rf "$shelf_test_dir"' EXIT
xcrun swiftc Shared/LiveChannels.swift Shared/TopShelfCards.swift Telly/BBCService.swift Telly/Catalogue.swift Telly/Discovery.swift Telly/ITVCatalogue.swift Telly/Profiles.swift Telly/WatchHistory.swift Telly/TopShelfFeed.swift Tests/TopShelfTests.swift -o "$shelf_test_dir/shelf-tests"
"$shelf_test_dir/shelf-tests"
