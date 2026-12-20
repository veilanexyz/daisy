#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export DOTNET_CLI_HOME="$PWD/.build/dotnet" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false
dotnet publish Windows/daisy.csproj -c Release -o .build/windows "$@"
cp Windows/WebView2-*.txt .build/windows/
