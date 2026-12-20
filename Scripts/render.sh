#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -DARTWORK -module-cache-path "$PWD/.build/cache" App/{Art,Home,Journal,Library,Practices,Session,Sync,Vault}.swift Scripts/Render.swift -o .build/render
.build/render
cp .build/mac.png Docs/mac.png
cp .build/phone.png Docs/phone.png
