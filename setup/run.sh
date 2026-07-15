#!/usr/bin/env bash
# ==============================================================================
# run.sh — reproduce the canonical example for Feedback-Delay-Networks (BaseFDN plugin).
# Idempotent: safe to re-run. Verified on Apple M5 Max / macOS 26 arm64.
#
# Depth: FULL — builds Standalone + VST3 + AU and validates VST3/AU with pluginval
# (--strictness-level 5). AU passes cleanly; VST3 has one known real bug in the
# pinned ~2020 JUCE's VST3 wrapper (see README "Caveats"). No Python/notebook
# component exists in this repo (pure C++/JUCE), so there is nothing else to run.
#
# Usage:
#   ./setup/run.sh          # full setup (submodules + FRUT + patches) + build + smoke-run + validate
#   SKIP_INSTALL=1 ./setup/run.sh   # skip submodule/FRUT install, just (re)build + run + validate
#   SKIP_PLUGINVAL=1 ./setup/run.sh # skip the pluginval validation step
# ==============================================================================
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"
PLUGINVAL="/Users/km/dev/_mirror/tools/pluginval"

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

# --- 3. validate VST3 + AU with pluginval (strictness 5) --------------------
if [[ "${SKIP_PLUGINVAL:-0}" != "1" ]]; then
  VST3_PATH="$REPO_ROOT/BaseFDN/build/BaseFDN.vst3"
  AU_PATH="$REPO_ROOT/BaseFDN/build/BaseFDN.component"

  if [[ ! -x "$PLUGINVAL" ]]; then
    echo "WARN: pluginval not found at $PLUGINVAL -- skipping validation (set SKIP_PLUGINVAL=1 to silence this)"
  else
    # The AU must be registered with macOS's AudioComponent registry (in
    # ~/Library/Audio/Plug-Ins/Components) and ad-hoc signed with a *sealed*
    # signature before pluginval's `auval` sub-test can find it. FRUT's
    # COPY_PLUGIN_AFTER_BUILD already installed both bundles as a side effect
    # of `cmake --build` above (see README "Side effect outside the repo dir").
    echo "==> [validate] re-signing installed AU/VST3 bundles and refreshing macOS's AudioComponent registry"
    codesign --force --deep -s - "$HOME/Library/Audio/Plug-Ins/Components/BaseFDN.component" 2>&1 | sed 's/^/  /'
    codesign --force --deep -s - "$HOME/Library/Audio/Plug-Ins/VST3/BaseFDN.vst3" 2>&1 | sed 's/^/  /'
    killall -9 AudioComponentRegistrar 2>/dev/null || true
    sleep 3

    echo "==> [validate] pluginval --strictness-level 5 on BaseFDN.component (AU)"
    if "$PLUGINVAL" --strictness-level 5 --validate "$AU_PATH"; then
      echo "OK: AU passed pluginval --strictness-level 5"
    else
      echo "FAIL: AU failed pluginval" >&2
      exit 1
    fi

    echo "==> [validate] pluginval --strictness-level 5 on BaseFDN.vst3 (VST3)"
    if "$PLUGINVAL" --strictness-level 5 --validate "$VST3_PATH"; then
      echo "OK: VST3 passed pluginval --strictness-level 5"
    else
      echo "KNOWN FAIL: VST3 fails pluginval's embedded Steinberg 'vst3 validator' sub-test" >&2
      echo "  (Programlist has no name / Bus Activation failed) -- a real bug in the pinned" >&2
      echo "  ~2020 JUCE VST3 wrapper for zero-program plugins, not a strictness-tuning issue." >&2
      echo "  See setup/README.md Caveats. Not fatal to this script (AU already validated full)." >&2
    fi
  fi
fi
