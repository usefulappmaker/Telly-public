#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
next_test_dir="$(mktemp -d)"
trap 'rm -rf "$next_test_dir"' EXIT
xcrun swiftc Shared/LiveChannels.swift Telly/BBCService.swift Telly/Catalogue.swift Telly/Discovery.swift Telly/ITVCatalogue.swift Telly/AirDates.swift Telly/NextEpisode.swift Tests/NextEpisodeTests.swift -o "$next_test_dir/next-tests"
"$next_test_dir/next-tests"
