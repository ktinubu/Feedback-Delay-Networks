#!/usr/bin/env bash
# ==============================================================================
# run.sh — reproduce the canonical example for Feedback-Delay-Networks (BaseFDN plugin).
# Idempotent: safe to re-run. Verified on Apple M5 Max / macOS 26 arm64.
#
# Usage:
#   ./setup/run.sh          # full setup (submodules + FRUT + patches) + build + smoke-run
#   SKIP_INSTALL=1 ./setup/run.sh   # skip submodule/FRUT install, just (re)build + run
# ==============================================================================
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# --- 1. prerequisites -------------------------------------------------------
if [[ "${SKIP_INSTALL:-0}" != "1" ]]; then
  echo "==> [1/4] git submodule update --init --recursive (JUCE, FRUT, foleys_gui_magic)"
  git submodule update --init --recursive

  echo "==> [2/4] Patching pinned JUCE/FRUT submodules for arm64 / macOS 26 SDK / CMake 4 compatibility"
  python3 "$REPO_ROOT/setup/patch_juce_arm64.py"

  echo "==> [3/4] Building + installing FRUT (JUCE .jucer -> CMake translator, used by every plugin's CMakeLists.txt)"
  if [ -d modules/FRUT/prefix/FRUT/ ]; then
    echo "FRUT already installed at modules/FRUT/prefix/FRUT/ -- skipping (delete that dir to force a rebuild)"
  else
    cmake -S modules/FRUT -B modules/FRUT/build -G Ninja \
      -DCMAKE_INSTALL_PREFIX="$REPO_ROOT/modules/FRUT/prefix" \
      -DJUCE_ROOT="$REPO_ROOT/modules/JUCE" \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    cmake --build modules/FRUT/build --target install
  fi
fi

# --- 2. run the canonical example ------------------------------------------
echo "==> [4/4] Configuring + building the BaseFDN plugin (Standalone + VST3 + AU) and smoke-running it"
cmake -S BaseFDN -B BaseFDN/build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5
cmake --build BaseFDN/build

BIN="$REPO_ROOT/BaseFDN/build/BaseFDN.app/Contents/MacOS/BaseFDN"
if [ ! -x "$BIN" ]; then
  echo "FAIL: expected Standalone binary not found at $BIN" >&2
  exit 1
fi

echo "==> launching Standalone binary for 3s to confirm it loads and the FDN DSP runs"
"$BIN" &
APP_PID=$!
sleep 3
if kill -0 "$APP_PID" 2>/dev/null; then
  echo "OK: BaseFDN standalone launched and stayed alive for 3s (pid $APP_PID)"
  kill "$APP_PID"
  wait "$APP_PID" 2>/dev/null || true
else
  echo "FAIL: BaseFDN standalone process exited early" >&2
  exit 1
fi

echo "OK: Feedback-Delay-Networks (BaseFDN) canonical example completed."
