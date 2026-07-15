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
  pluginval 1.0.4 (`/Users/km/dev/_mirror/tools/pluginval`).
- Depth reached: **full** — the BaseFDN plugin builds all three of its real formats
  (Standalone/VST3/AU), the Standalone binary launches and runs its FDN reverb DSP (verified by real
  console output, see below), and the built **AU passes `pluginval --strictness-level 5` with exit
  code 0** (`AU VALIDATION SUCCEEDED` from `auval`, then pluginval's own `SUCCESS`). VST3 builds and
  passes every pluginval category except one real, pre-existing JUCE-wrapper bug (see Caveats) — not
  a strictness-tuning issue. There is no Python/notebook component anywhere in this repo (confirmed:
  `find . -iname '*.ipynb' -o -iname '*.py'` outside `setup/` returns nothing) — it's pure C++/JUCE,
  so building+validating the plugin formats *is* the full canonical example.
- Wall-clock to reproduce: **~1–2 min** from a clean state on this machine (`time ./setup/run.sh`
  measured 38s once submodules were already cloned; a fully cold clone adds ~1–2 min for the JUCE
  submodule). Re-running is idempotent and takes **~3s** to rebuild plus **~25s** to re-run both
  pluginval validation passes (`SKIP_PLUGINVAL=1 ./setup/run.sh` skips validation).
- Extra disk used: **~470 MB** (`modules/` submodules ≈204 MB, `modules/FRUT/build` ≈117 MB,
  `modules/FRUT/prefix` ≈33 MB, `BaseFDN/build` ≈114 MB). Well under the 5 GB budget.

## Prerequisites
- cmake 4.4.0, ninja 1.13.2, Xcode 26.6 command-line tools (already installed on this machine).
- Submodules (initialized by `run.sh`, pinned by `.gitmodules`):
  `modules/JUCE` (commit `02bbe31c`, ~2020 vintage — predates Apple Silicon and current macOS SDKs),
  `modules/FRUT` (commit `f89e1646`), `modules/foleys_gui_magic` (commit `979c2ed5`).
- **No Python/uv needed** — this is a pure C++/CMake repo.

### Compatibility patches (the actual work of this smoke test, still the foundation at full depth)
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

### 7th patch (full depth only): fix `BaseFDN/CMakeLists.txt`'s invalid AU manufacturer code
This one touches the repo's **own** tracked file (`BaseFDN/CMakeLists.txt` line 40), not a
submodule, and is committed directly (no script needed — it's a one-line, permanent fix):
`PLUGIN_MANUFACTURER_CODE "KAJ"` → `"KAJz"`. An AU manufacturer/subtype/type code is a 4-byte
`OSType`; the repo's own upstream value `"KAJ"` is only **3** characters. Old macOS silently
tolerated/padded this, but this machine's `AudioComponentRegistrar` refuses to parse it at all
(confirmed via `/usr/bin/log stream --predicate 'process == "AudioComponentRegistrar"'` while
running `auval -a`: `trouble parsing Info.plist's AudioComponents, key (null)`), so the AU never
registers with macOS and both `auval` and `pluginval`'s AU test report "no types found" — a build
success that's functionally a dead plugin. Padding to 4 characters (`"KAJz"`) fixes registration
with no other behavior change (`PLUGIN_CODE "COPN"`, the actual plugin identity code, is untouched).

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

# 6. (full depth) validate the installed VST3/AU with pluginval --strictness-level 5.
# cmake --build already auto-installed both into ~/Library/Audio/Plug-Ins/{VST3,Components}/
# (FRUT's COPY_PLUGIN_AFTER_BUILD). The AU must be re-signed with a *sealed* ad-hoc signature and
# macOS's AudioComponent registry refreshed before it can be found:
codesign --force --deep -s - ~/Library/Audio/Plug-Ins/Components/BaseFDN.component
codesign --force --deep -s - ~/Library/Audio/Plug-Ins/VST3/BaseFDN.vst3
killall -9 AudioComponentRegistrar   # forces a registry rescan; harmless, respawns instantly
sleep 3
/Users/km/dev/_mirror/tools/pluginval --strictness-level 5 --validate BaseFDN/build/BaseFDN.component  # AU: SUCCESS
/Users/km/dev/_mirror/tools/pluginval --strictness-level 5 --validate BaseFDN/build/BaseFDN.vst3        # VST3: known FAIL, see Caveats
```
All of the above is wrapped in `./setup/run.sh` (idempotent — safe to re-run; `SKIP_INSTALL=1
./setup/run.sh` skips steps 1–3 and just reconfigures/rebuilds/runs/validates; `SKIP_PLUGINVAL=1`
additionally skips step 6).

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
`pluginval --strictness-level 5` against the AU ends (real trimmed output from this machine):
```
Starting tests in: pluginval / auval...
  PASS
...
AU VALIDATION SUCCEEDED.
-----------------------------------------------------------------
...
SUCCESS
```
`run.sh` prints `OK: AU passed pluginval --strictness-level 5` and exits 0 overall. The VST3 run
against the same build prints `KNOWN FAIL: VST3 fails pluginval's embedded Steinberg 'vst3
validator' sub-test` (details in Caveats) but does **not** fail the script — AU alone already
clears the sweep-brief bar ("mark full when a real format builds AND passes validation").

## Caveats / boundary
- **VST3 fails one real sub-test of pluginval, not a strictness-tuning issue**: at
  `--strictness-level 5`, VST3 passes every pluginval category (scan, open cold/warm, editor,
  automation, automatable parameters, `auval` compatibility shim, locale, bus layouts/activation
  probing, audio processing at 8 sample-rate/block-size combos, state) *except* the embedded
  Steinberg `vst3 validator` sub-tool, which reports `Programlist 000->Program 000: has no
  name!!!`, `Valid State Transition 32bits` failed, and `Bus activation failed` (exit code 255).
  This is a known class of bug in JUCE's VST3 wrapper for plugins that report **zero** VST
  programs (BaseFDN has none) — the wrapper still synthesizes a default program-list entry but
  never names it, and Steinberg's own validator (stricter than pluginval's own checks) rejects
  that. Fixing it requires patching JUCE's `juce_VST3_Wrapper.cpp` internals (a materially bigger
  change than the arm64 compat patches), which was out of scope for this pass — documented here as
  the honest boundary rather than silently claimed as passing. AU is unaffected (AU has no
  equivalent "named program list" requirement) and is the format we validate as PASS for "full".
- **Standalone + AU + VST3 all build**; the reverb's audio *quality*/impulse response was not
  independently verified beyond "produces bounded, non-NaN FDN mixing-matrix output" (see console
  snippet above) — there's no Python/notebook analysis tooling in this repo to cross-check against.
  The other four sibling plugins (`ChorusFDN`, `AmpFeedbackFDN`, `LevelDependentFDN`,
  `SchroederArch2`) share the same `shared/` DSP code and CMake pattern as `BaseFDN`, so the same
  patches should unblock them too, but that's still untested (out of scope: brief only asked for
  the canonical `BaseFDN` example).
- **The 6 JUCE/FRUT submodule patches + the 1 repo-level manufacturer-code fix are the real
  boundary**: this repo's pinned JUCE (2020) + current toolchain (arm64 Mac, macOS 26 SDK, CMake 4,
  clang 21) is fundamentally incompatible without them, and macOS's AU registry is fundamentally
  incompatible with a 3-character manufacturer code — these aren't time/cost overruns, they're hard
  compile/registration walls that needed source-level fixes.
- `foleys_gui_magic` submodule is cloned (required by `.gitmodules`) but BaseFDN's GUI is generated
  from `Source/gui.xml` via that module; we did not open/interact with the plugin's actual GUI window,
  only confirmed the process runs headlessly (pluginval's "Editor"/"Open editor whilst processing"
  categories do open it programmatically and pass, for both AU and VST3).
- Linker warnings about `libr8lib.a` being "built for newer macOS version (26.0) than being linked
  (11.0)" are harmless (JUCE's default `-mmacosx-version-min=10.11`-era deployment target vs. the
  shared/r8lib helper library compiled with the ambient SDK default); did not chase this further.
- **Side effect outside the repo dir**: FRUT's default `COPY_PLUGIN_AFTER_BUILD` behavior installs
  the built VST3/AU into `~/Library/Audio/Plug-Ins/{VST3,Components}/BaseFDN.*` as part of
  `cmake --build`. This is standard JUCE/CMake behavior (not something `run.sh` does explicitly).
  At full depth this is now load-bearing: pluginval's AU test requires the AU to be registered with
  macOS from exactly this location, and `run.sh` additionally re-signs it there (ad-hoc) and
  restarts `AudioComponentRegistrar` (a user-level daemon; harmless, respawns instantly) to force
  the registry to pick up the new binary. Expect `~/Library/Audio/Plug-Ins/{VST3,Components}/BaseFDN.*`
  to persist after `./setup/run.sh` runs — removing them will make subsequent AU pluginval runs
  fail with "no types found" until the next `cmake --build` reinstalls them.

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
- pluginval's AU test reports `Num plugins found: 0` / `No types found. This usually means... an AU
  that isn't found by macOS` → the AU isn't registered yet. Confirm it's installed at
  `~/Library/Audio/Plug-Ins/Components/BaseFDN.component` (rebuild if not — see side-effect note
  above), then re-sign it (`codesign --force --deep -s - <path>` — a bare `codesign -s -` without
  `--force --deep` leaves an *unsealed* signature that macOS also refuses to register) and force a
  rescan with `killall -9 AudioComponentRegistrar`. Confirm via `auval -v aufx COPN KAJz` directly.
- `auval`/pluginval silently can't find a freshly-built AU even after re-signing → check
  `/usr/bin/log stream --style compact --predicate 'process == "AudioComponentRegistrar"'` while
  running `auval -a` in another terminal for a `trouble parsing Info.plist's AudioComponents`
  line — this is how the invalid 3-character `PLUGIN_MANUFACTURER_CODE "KAJ"` bug (fixed in
  `BaseFDN/CMakeLists.txt`, see "7th patch" above) was diagnosed. Note plain `zsh`/`log` is a shell
  builtin on macOS that shadows `/usr/bin/log` — always invoke it with the full path.
- VST3 `pluginval` fails with `Programlist 000->Program 000: has no name!!!` / `Bus activation
  failed` / `vst3 validator exited with code: 255` → this is the one known, unfixed JUCE-wrapper bug
  documented in Caveats, not a local environment issue. AU is the format validated as passing.
