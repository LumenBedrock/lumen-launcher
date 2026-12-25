#!/usr/bin/env bash
set -euo pipefail

if [ "$(uname -sm)" != 'Darwin arm64' ]; then
  echo 'This build requires an Apple Silicon Mac.' >&2
  exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE_APP="${MCPELAUNCHER_APP:-/Applications/Minecraft Bedrock Launcher.app}"
if [ ! -x "$BASE_APP/Contents/MacOS/mcpelauncher-client" ] ||
  ! lipo -verify_arch arm64 "$BASE_APP/Contents/MacOS/mcpelauncher-client" 2>/dev/null; then
  echo 'Install the upstream Apple Silicon launcher or set MCPELAUNCHER_APP to its app path.' >&2
  exit 1
fi

WORK="$ROOT/build/macos-engine"
SOURCE="$WORK/source"
PIN=fb58aa2dbd966573844fc3fe53dadcddb6719009
PATCH="$ROOT/packaging/macos/libc-shim.patch"
mkdir -p "$SOURCE"
git -C "$SOURCE" init -q
git -C "$SOURCE" config remote.origin.url https://github.com/minecraft-linux/mcpelauncher-manifest.git
if ! git -C "$SOURCE" cat-file -e "$PIN^{commit}" 2>/dev/null; then
  git -C "$SOURCE" fetch --depth 1 origin "$PIN"
fi
git -C "$SOURCE" checkout -q --detach "$PIN"
git -C "$SOURCE" submodule update --init --recursive --depth 1 --jobs 8
if ! git -C "$SOURCE/libc-shim" apply --reverse --check "$PATCH" 2>/dev/null; then
  git -C "$SOURCE/libc-shim" apply "$PATCH"
fi

cmake -S "$SOURCE" -B "$WORK/objects" -G Ninja -DCMAKE_POLICY_VERSION_MINIMUM=4.0 \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_UI=OFF -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_SYSTEM_PROCESSOR=aarch64 -DOPENSSL_ROOT_DIR="$(brew --prefix openssl@3)" \
  -DMSA_DAEMON_PATH=. -DXAL_WEBVIEW_QT_PATH=. -DENABLE_DEV_PATHS=OFF -DUSE_OWN_CURL=OFF
cmake --build "$WORK/objects" --target mcpelauncher-client

ARCHIVE="$WORK/mcpelauncher-updates-arm64-release.zip"
curl -fsSL https://github.com/minecraft-linux/mcpelauncher-updates/releases/download/v26.40.1/mcpelauncher-updates-arm64-release.zip -o "$ARCHIVE"
printf '%s  %s\n' '5e3050816ba49c6a94dc119ccd5d38a3fd8fb2924da511bfb1b63a5bffd5c880' "$ARCHIVE" | shasum -a 256 -c
MODS="$HOME/Library/Application Support/mcpelauncher/mods"
mkdir -p "$MODS"
unzip -qn "$ARCHIVE" -d "$MODS"

BUNDLE="$WORK/Minecraft Bedrock Launcher.app"
if [ ! -d "$BUNDLE" ]; then
  ditto "$BASE_APP" "$BUNDLE"
fi
install -m 755 "$WORK/objects/mcpelauncher-client/mcpelauncher-client" "$BUNDLE/Contents/MacOS/mcpelauncher-client"
