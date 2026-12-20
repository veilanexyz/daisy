#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -module-cache-path "$PWD/.build/cache" App/Practices.swift Scripts/Export.swift -o .build/export
.build/export > Client/data.js
