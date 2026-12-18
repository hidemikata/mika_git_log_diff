#!/usr/bin/env bash
set -euo pipefail

# リポジトリルートで純ロジックのテストをビルドして実行する。
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p build
swiftc -swift-version 5 Sources/Diff.swift Sources/Log.swift Sources/Git.swift Tests/LogicTests/main.swift -o build/logic-tests
./build/logic-tests
