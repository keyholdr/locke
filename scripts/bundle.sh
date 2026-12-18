#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/.build/Locke.app"
vendor="$PWD/.build/vendor"
resources="$app/Contents/Resources"
engines="$resources/Runtime/Engines"
mkdir -p "$app/Contents/MacOS" "$engines"
cp Resources/Info.plist "$app/Contents/"
ditto Resources/Providers "$resources/Providers"
cp Sources/LockeRuntime/Models.json "$resources/"
cp "$1/Locke" "$app/Contents/MacOS/"
cp Runtime/worker.mjs Runtime/mlx_server.py "$resources/Runtime/"
cp "$(command -v node)" "$resources/Runtime/node"
if [[ ! -f "$engines/.ready" || "$vendor/.ready" -nt "$engines/.ready" ]]; then
  cp "$vendor/llama/llama-server" "$vendor/llama/LICENSE" "$engines/"
  cp "$vendor/EngineVersions.json" "$engines/"
  ditto Runtime/node_modules "$resources/Runtime/node_modules"
  ditto "$vendor/python/cpython-3.12.12-macos-aarch64-none" "$engines/python"
  ditto "$vendor/mlx" "$engines/mlx"
  touch "$engines/.ready"
fi
if [[ ! -f "$resources/Locke.icns" || scripts/Icon.swift -nt "$resources/Locke.icns" ]]; then
  swift scripts/Icon.swift .build/Locke.iconset
  iconutil -c icns .build/Locke.iconset -o "$resources/Locke.icns"
fi
codesign --force --sign - --identifier org.locke.desktop "$app"
echo "Built $app"
