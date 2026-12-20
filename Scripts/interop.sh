#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DOTNET_CLI_HOME="$PWD/.build/dotnet" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false
export JAVA_HOME="${JAVA_HOME:-$PWD/.build/tooling/java/Contents/Home}"
export PATH="$JAVA_HOME/bin:$PATH"
mkdir -p .build/interop
javac -encoding UTF-8 -d .build/interop Android/Link.java Tests/Interop/Guest.java
dotnet build Tests/Interop/Check.csproj -o .build/interop -p:NuGetAudit=false
swiftc -module-cache-path "$PWD/.build/cache" App/{Art,Home,Journal,Library,Practices,Session,Sync,Vault}.swift Tests/LinkTests.swift -o .build/LinkTests
if [[ "${1:-}" != "--build-only" ]]; then
  .build/LinkTests
  dotnet .build/interop/Check.dll | .build/LinkTests --guest
  dotnet .build/interop/Check.dll | java -cp .build/interop org.daisyjournal.daisy.Guest
fi
