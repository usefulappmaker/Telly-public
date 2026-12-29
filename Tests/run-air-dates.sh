#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
air_test_dir="$(mktemp -d)"
trap 'rm -rf "$air_test_dir"' EXIT
xcrun swiftc Shared/LiveChannels.swift Telly/BBCService.swift Telly/Catalogue.swift Telly/Discovery.swift Telly/ITVCatalogue.swift Telly/AirDates.swift Tests/AirDateTests.swift -o "$air_test_dir/air-tests"
"$air_test_dir/air-tests"
