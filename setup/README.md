# Feedback-Delay-Networks — setup & canonical example (khaledt-dev)

> Private mirror of `jatinchowdhury18/Feedback-Delay-Networks`. This folder documents **exactly** how the
> canonical example was brought up on this machine, reproducibly via `./setup/run.sh`.

## What this repo is / what the canonical example does
A JUCE/C++ research project implementing several feedback delay network (FDN) reverb plugins
(`BaseFDN`, `ChorusFDN`, `AmpFeedbackFDN`, `LevelDependentFDN`, `SchroederArch2`, `FBExperiment`).
There is no Python/notebook component — everything is a JUCE audio plugin built via FRUT (a
`.jucer` → CMake translator) against a vendored JUCE submodule. **`BaseFDN`** is the repo's own
documented "how to build a plugin from this repo" walkthrough (see the top-level `README.md`), so
it's the canonical example: it builds Standalone + VST3 + AU and bundles the `ReverbTester` test
bench (`-DBUILD_WITH_REVERB_TESTER`, on by default).

## System it was verified on
- Apple M5 Max, macOS 26.4 arm64 (Darwin), Xcode 26.6 / Apple clang 21.0.0. CMake 4.4.0, Ninja 1.13.2.
- Depth reached: **smoke** — prereqs install, FRUT and the BaseFDN plugin (Standalone/VST3/AU) build
  cleanly, and the built Standalone binary launches and runs its FDN reverb DSP (verified by real
  console output, see below).
- Wall-clock to reproduce: **~1–2 min** from a clean state on this machine (`time ./setup/run.sh`
  measured 38s once submodules were already cloned; a fully cold clone adds ~1–2 min for the JUCE
  submodule). Re-running is idempotent and takes **~3s** (nothing to rebuild).
- Extra disk used: **~470 MB** (`modules/` submodules ≈204 MB, `modules/FRUT/build` ≈117 MB,
  `modules/FRUT/prefix` ≈33 MB, `BaseFDN/build` ≈114 MB). Well under the 5 GB smoke budget.

## Prerequisites
- cmake 4.4.0, ninja 1.13.2, Xcode 26.6 command-line tools (already installed on this machine).
- Submodules (initialized by `run.sh`, pinned by `.gitmodules`):
  `modules/JUCE` (commit `02bbe31c`, ~2020 vintage — predates Apple Silicon and current macOS SDKs),
  `modules/FRUT` (commit `f89e1646`), `modules/foleys_gui_magic` (commit `979c2ed5`).
- **No Python/uv needed** — this is a pure C++/CMake repo.

### Compatibility patches (the actual work of this smoke test)
The pinned JUCE/FRUT submodule commits predate Apple Silicon Macs and the macOS 26 SDK / CMake 4,
so a stock build fails with several hard errors. `setup/run.sh` applies `setup/patch_juce_arm64.py`
(idempotent, safe to re-run) to the submodule working trees before building:

1. **`cmake_minimum_required(VERSION 3.4)`** in FRUT/JUCE's CMakeLists — CMake 4 dropped compatibility
   below 3.5 outright. Worked around with `-DCMAKE_POLICY_VERSION_MINIMUM=3.5` on every `cmake`
   invocation (no source patch needed for this one).
2. **`objc_msgSend_fpret` undeclared** (`juce_osx_ObjCHelpers.h`) — this symbol is an x86-only objc
   ABI helper that doesn't exist on arm64. Guarded the typedef/helper and its one caller (a legacy
   trackpad `deviceDeltaX` scroll path) out on arm64.
3. **`CGWindowListCreateImage` "obsoleted in macOS 15.0"** (`juce_mac_Windowing.mm`) — hard compile
   error in the macOS 26 SDK headers. Resolved the symbol via `dlsym` at runtime instead (it's still
   present in the OS); only affects an unused window-snapshot helper.
4. **`asm ("int $3")` unrecognized instruction** (`juce_PlatformDefs.h`, `JUCE_BREAK_IN_DEBUGGER`) —
   x86 breakpoint opcode doesn't assemble on arm64. Switched to `__builtin_debugtrap()` on arm64.
5. **FRUT's own `Jucer2Reprojucer` tool fails under `-Werror -Weverything`** — modern clang 21 adds
   warnings (`-Wnrvo`, `-Wswitch-default`, `-Wextra-semi-stmt`) this ~2019 code trips. Dropped
   `-Werror` from FRUT's "Xcode (MacOSX)" `maximum_warnings` flag set (warnings are harmless).
6. **`AudioBuffer` ambiguous** (`juce_AU_Wrapper.mm`, AU plugin format only) — the macOS 26 SDK's
   `CoreAudioTypes.framework` now exposes a global C `AudioBuffer` typedef that collides with
   `juce::AudioBuffer` used unqualified inside `namespace juce`. Fully qualified as
   `juce::AudioBuffer<float>`.

These patches touch files inside the `modules/JUCE` and `modules/FRUT` **submodules only** (not this
repo's own tracked files), so they show up as "dirty" submodule content in `git status` — they are
**not** committed to the submodules' own history (we don't have push access to JUCE/FRUT upstream
anyway). `setup/patch_juce_arm64.py` re-applies them idempotently every time `run.sh` runs, so a
fresh `git submodule update --init --recursive` + `run.sh` reproduces the working state from scratch.

## Exact steps performed (copy-paste reproducible)
```bash
cd /Users/km/dev/Feedback-Delay-Networks

# 1. submodules
git submodule update --init --recursive

# 2. idempotent compat patches (see list above)
python3 setup/patch_juce_arm64.py

# 3. build + install FRUT (the .jucer -> CMake translator every plugin's CMakeLists.txt needs)
cmake -S modules/FRUT -B modules/FRUT/build -G Ninja \
  -DCMAKE_INSTALL_PREFIX="$PWD/modules/FRUT/prefix" \
  -DJUCE_ROOT="$PWD/modules/JUCE" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5
cmake --build modules/FRUT/build --target install

# 4. configure + build the BaseFDN plugin (Standalone + VST3 + AU)
cmake -S BaseFDN -B BaseFDN/build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5
cmake --build BaseFDN/build

# 5. smoke-run the Standalone binary
BaseFDN/build/BaseFDN.app/Contents/MacOS/BaseFDN &
sleep 3 && kill %1
```
All of the above is wrapped in `./setup/run.sh` (idempotent — safe to re-run; `SKIP_INSTALL=1
./setup/run.sh` skips steps 1–3 and just reconfigures/rebuilds/runs).

## Expected output
`cmake --build BaseFDN/build` ends with all three plugin formats built and auto-installed:
```
-- Installing: /Users/km/Library/Audio/Plug-Ins/VST3/BaseFDN.vst3/...
-- Installing: /Users/km/Library/Audio/Plug-Ins/Components/BaseFDN.component/...
```
Launching the Standalone binary starts its audio device + the `ReverbTester` test bench, which
prints live FDN mixing-matrix / signal values to the console (real trimmed output from this
machine, one launch):
```
-0.3427, +0.3444, -0.2932, -0.0526, -0.1499, +0.1322, -0.1238, +0.1129, -0.2073, +0.3074, -0.5056, -0.4626
+0.3694, -0.3001, +0.2823, -0.0969, +0.0551, +0.0225, +0.0700, +0.1285, +0.0030, -0.1671, -0.7899, +0.0871
...
```
`run.sh` treats "process is still alive 3s after launch" as PASS:
```
OK: BaseFDN standalone launched and stayed alive for 3s (pid 43243)
OK: Feedback-Delay-Networks (BaseFDN) canonical example completed.
```

## Caveats / boundary
- **This is a smoke test, not an audio-correctness check**: we confirm the plugin builds and the
  process launches + emits DSP output without crashing for 3s. We did not validate the reverb's
  audio quality/impulse response, load it in a real DAW/`pluginval`, or run the other four plugins
  (`ChorusFDN`, `AmpFeedbackFDN`, `LevelDependentFDN`, `SchroederArch2`) — they share the same
  `shared/` DSP code and CMake pattern as `BaseFDN`, so the same patches should unblock them, but
  that's untested. Next sweep: run `pluginval` against the VST3/AU, or build the other four plugins.
- **The 6 patches above are the real boundary**: this repo's pinned JUCE (2020) + current toolchain
  (arm64 Mac, macOS 26 SDK, CMake 4, clang 21) is fundamentally incompatible without them — this
  isn't a time/cost overrun, it's a hard compile-error wall that needed source-level fixes to the
  vendored JUCE/FRUT submodules (not this repo's own code).
- `foleys_gui_magic` submodule is cloned (required by `.gitmodules`) but BaseFDN's GUI is generated
  from `Source/gui.xml` via that module; we did not open/interact with the plugin's actual GUI window,
  only confirmed the process runs headlessly.
- Linker warnings about `libr8lib.a` being "built for newer macOS version (26.0) than being linked
  (11.0)" are harmless (JUCE's default `-mmacosx-version-min=10.11`-era deployment target vs. the
  shared/r8lib helper library compiled with the ambient SDK default); did not chase this further at
  smoke depth.
- **Side effect outside the repo dir**: FRUT's default `COPY_PLUGIN_AFTER_BUILD` behavior installs
  the built VST3/AU into `~/Library/Audio/Plug-Ins/{VST3,Components}/BaseFDN.*` as part of
  `cmake --build`. This is standard JUCE/CMake behavior (not something `run.sh` does explicitly) and
  is adhoc-signed/harmless, but it does write outside `<dir>`; we removed those copies after
  verifying the smoke test to leave the machine clean. Expect them to reappear on the next
  `./setup/run.sh`.

## Troubleshooting
- `cmake_minimum_required(VERSION 3.4)` errors on CMake 4 → fixed by passing
  `-DCMAKE_POLICY_VERSION_MINIMUM=3.5` (do this on **every** `cmake -S/-B` invocation in this repo,
  not just the first).
- `use of undeclared identifier 'objc_msgSend_fpret'` / `unrecognized instruction mnemonic ... int $3`
  / `'CGWindowListCreateImage' is unavailable` / `reference to 'AudioBuffer' is ambiguous` → these are
  exactly the four source-level arm64/SDK issues patch_juce_arm64.py fixes; if you see them, the patch
  script didn't run or a submodule commit changed underneath it (the script warns to stderr and
  leaves that file alone rather than guessing).
- `Jucer2Reprojucer` (FRUT's own build tool) fails with a wall of `-Weverything` `-Werror` messages
  (`-Wnrvo`, `-Wswitch-default`, `-Wextra-semi-stmt`, ...) → fixed by patch #5 above (drops `-Werror`
  from FRUT's own compile flags for its Xcode/macOS export target).
- If `modules/FRUT/prefix/FRUT/` already exists from a previous partial run, `run.sh` treats FRUT as
  already installed and skips rebuilding it (matches the repo's own `setup.sh` behavior). Delete that
  directory to force a clean FRUT rebuild.
