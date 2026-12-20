#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -module-cache-path "$PWD/.build/cache" App/Practices.swift App/Journal.swift App/Vault.swift Tests/JournalTests.swift -o .build/JournalTests
.build/JournalTests
