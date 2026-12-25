#!/usr/bin/env bash
# Run the locally built Lumen launcher.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [ "$(uname -s)" = Darwin ]; then
  DEFAULT_APP="$ROOT/build/macos-engine/Minecraft Bedrock Launcher.app"
  if [ ! -x "$DEFAULT_APP/Contents/MacOS/mcpelauncher-client" ]; then
    DEFAULT_APP='/Applications/Minecraft Bedrock Launcher.app'
  fi
  ENGINE_DIR="${MCPELAUNCHER_APP:-$DEFAULT_APP}/Contents/MacOS"
  if [ ! -x "$ENGINE_DIR/mcpelauncher-client" ] || ! lipo -verify_arch "$(uname -m)" "$ENGINE_DIR/mcpelauncher-client" 2>/dev/null; then
    echo "Install the matching macOS build of Minecraft Bedrock Launcher in /Applications (or set MCPELAUNCHER_APP)." >&2
    exit 1
  fi
  export PATH="$ENGINE_DIR:$PATH"
  exec "$ROOT/build/mcpelauncher-ui-qt/mcpelauncher-ui-qt" "$@"
fi

# Linux data and settings.
LUMEN_HOME="${LUMEN_HOME:-$HOME/Lumen}"
if ps -eo comm | grep -q mcpelauncher-cl; then echo "game already running" >&2; exit 1; fi
mkdir -p "$HOME/.local/share/lumen-launcher" "$LUMEN_HOME"
ln -sfn "$LUMEN_HOME" "$HOME/.local/share/lumen-launcher/mcpelauncher"
# our own build of the game engine (../lumen-engine); LUMEN_USE_FLATPAK=1 falls back to the flatpak's
ENGINE_BIN="$ROOT/../lumen-engine/bldc/mcpelauncher-client/mcpelauncher-client"
if [ -x "$ENGINE_BIN" ]; then
  export LUMEN_ENGINE="${LUMEN_ENGINE:-$ENGINE_BIN}"
  export LUMEN_MSA_DIR="${LUMEN_MSA_DIR:-$ROOT/../lumen-msa/stage}"
  # the engine looks up its data files (libsqliteX.so, gamecontrollerdb.txt) in <XDG_DATA_DIRS>/mcpelauncher
  export XDG_DATA_DIRS="$ROOT/../lumen-engine/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
fi
export PATH="$ROOT/scripts:$PATH"
export XDG_DATA_HOME="$HOME/.local/share/lumen-launcher" XDG_CONFIG_HOME="$HOME/.config/lumen-launcher" XDG_CACHE_HOME="$HOME/.cache/lumen-launcher"
export QT_QPA_PLATFORM=xcb  # runs via XWayland
exec "$ROOT/build/mcpelauncher-ui-qt/mcpelauncher-ui-qt" "$@"
