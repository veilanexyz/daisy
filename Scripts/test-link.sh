#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -module-cache-path "$PWD/.build/cache" App/{Art,Home,Journal,Library,Practices,Session,Sync,Vault}.swift Tests/LinkTests.swift -o .build/LinkTests
.build/LinkTests
