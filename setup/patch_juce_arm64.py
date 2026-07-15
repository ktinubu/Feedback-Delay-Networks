#!/usr/bin/env python3
"""
Idempotent compatibility patches for the pinned JUCE (commit 02bbe31c, ~2020) and
FRUT (commit f89e1646) submodules, required to build on:
  - Apple Silicon (arm64) -- these submodules predate arm64 Mac support
  - macOS 26 SDK / Xcode 26 (clang 21) -- newer SDK removed/obsoleted some APIs
  - CMake 4.x -- dropped compatibility with `cmake_minimum_required(VERSION 3.4)`

Each patch is a targeted string replacement. If the "new" text is already present
the patch is skipped (safe to re-run / re-clone submodules and re-run).
Run from the repo root: python3 setup/patch_juce_arm64.py
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

PATCHES = [
    # 1. objc_msgSend_fpret does not exist on arm64 (it's an x86 ABI concept for
    #    float-returning objc_msgSend variants). Guard the typedef/helper out on arm64.
    (
        ROOT / "modules/JUCE/modules/juce_core/native/juce_osx_ObjCHelpers.h",
        "#if ! JUCE_IOS\ntypedef double (*MsgSendFPRetFn) (id, SEL op, ...);\n"
        "static inline MsgSendFPRetFn getMsgSendFPRetFn() noexcept   "
        "{ return (MsgSendFPRetFn) (void*) objc_msgSend_fpret; }\n#endif",
        "#if ! JUCE_IOS && ! (defined (__arm64__) || defined (__aarch64__))\n"
        "typedef double (*MsgSendFPRetFn) (id, SEL op, ...);\n"
        "static inline MsgSendFPRetFn getMsgSendFPRetFn() noexcept   "
        "{ return (MsgSendFPRetFn) (void*) objc_msgSend_fpret; }\n#endif",
    ),
    # 2. Guard the one caller of getMsgSendFPRetFn() (legacy trackpad deviceDelta
    #    scroll-wheel path) out on arm64 to match patch 1.
    (
        ROOT / "modules/JUCE/modules/juce_gui_basics/native/juce_mac_NSViewComponentPeer.mm",
        "            else if ([ev respondsToSelector: @selector (deviceDeltaX)])\n"
        "            {\n"
        "                wheel.deltaX = checkDeviceDeltaReturnValue ((float) getMsgSendFPRetFn() (ev, @selector (deviceDeltaX)));\n"
        "                wheel.deltaY = checkDeviceDeltaReturnValue ((float) getMsgSendFPRetFn() (ev, @selector (deviceDeltaY)));\n"
        "            }",
        "           #if ! (defined (__arm64__) || defined (__aarch64__))\n"
        "            else if ([ev respondsToSelector: @selector (deviceDeltaX)])\n"
        "            {\n"
        "                wheel.deltaX = checkDeviceDeltaReturnValue ((float) getMsgSendFPRetFn() (ev, @selector (deviceDeltaX)));\n"
        "                wheel.deltaY = checkDeviceDeltaReturnValue ((float) getMsgSendFPRetFn() (ev, @selector (deviceDeltaY)));\n"
        "            }\n"
        "           #endif",
    ),
    # 3. CGWindowListCreateImage was marked "obsoleted in macOS 15.0" in the macOS 26
    #    SDK headers (hard compile error, not just a deprecation warning). Resolve it
    #    via dlsym at runtime instead of calling it directly -- the symbol is still
    #    present in the OS. This is only used by the (unused-in-this-smoke-test)
    #    window-snapshot helper.
    (
        ROOT / "modules/JUCE/modules/juce_gui_basics/native/juce_mac_Windowing.mm",
        "namespace juce\n{\n\nvoid LookAndFeel::playAlertSound()",
        "#include <dlfcn.h>\n\nnamespace juce\n{\n\nvoid LookAndFeel::playAlertSound()",
    ),
    (
        ROOT / "modules/JUCE/modules/juce_gui_basics/native/juce_mac_Windowing.mm",
        "        CGImageRef screenShot = CGWindowListCreateImage (CGRectNull,\n"
        "                                                         kCGWindowListOptionIncludingWindow,\n"
        "                                                         (CGWindowID) [nsWindow windowNumber],\n"
        "                                                         kCGWindowImageBoundsIgnoreFraming);",
        "        // CGWindowListCreateImage was marked obsolete in the macOS 15 SDK; resolve it via\n"
        "        // dlsym so this old JUCE snapshot code still compiles/links against newer SDKs\n"
        "        // (the symbol is still present in the OS at runtime as of macOS 15).\n"
        "        using CGWindowListCreateImageFn = CGImageRef (*) (CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption);\n"
        "        static CGWindowListCreateImageFn cgWindowListCreateImageFn\n"
        "            = (CGWindowListCreateImageFn) dlsym (RTLD_DEFAULT, \"CGWindowListCreateImage\");\n"
        "\n"
        "        CGImageRef screenShot = cgWindowListCreateImageFn != nullptr\n"
        "            ? cgWindowListCreateImageFn (CGRectNull,\n"
        "                                          kCGWindowListOptionIncludingWindow,\n"
        "                                          (CGWindowID) [nsWindow windowNumber],\n"
        "                                          kCGWindowImageBoundsIgnoreFraming)\n"
        "            : nullptr;",
    ),
    # 4. `asm ("int $3")` is an x86 breakpoint instruction and fails to assemble on
    #    arm64. Use __builtin_debugtrap() (works on both clang arm64 and x86_64).
    (
        ROOT / "modules/JUCE/modules/juce_core/system/juce_PlatformDefs.h",
        '#elif JUCE_GCC || JUCE_MAC\n  #if JUCE_NO_INLINE_ASM\n   #define JUCE_BREAK_IN_DEBUGGER       { }\n'
        '  #else\n   #define JUCE_BREAK_IN_DEBUGGER       { asm ("int $3"); }\n  #endif',
        '#elif JUCE_GCC || JUCE_MAC\n  #if JUCE_NO_INLINE_ASM\n   #define JUCE_BREAK_IN_DEBUGGER       { }\n'
        '  #elif defined (__arm64__) || defined (__aarch64__)\n   #define JUCE_BREAK_IN_DEBUGGER       { __builtin_debugtrap(); }\n'
        '  #else\n   #define JUCE_BREAK_IN_DEBUGGER       { asm ("int $3"); }\n  #endif',
    ),
    # 5. FRUT's own Jucer2Reprojucer tool is compiled with `-Werror -Weverything` on
    #    the "Xcode (MacOSX)" export target. Modern clang (21, from Xcode 26) emits
    #    several additional -Weverything warnings (-Wnrvo, -Wswitch-default,
    #    -Wextra-semi-stmt) on this ~2019 code, turning them into fatal errors.
    #    Drop -Werror so FRUT's own build tool compiles (warnings are harmless).
    (
        ROOT / "modules/FRUT/Jucer2Reprojucer/CMakeLists.txt",
        'COMPILER_FLAGS_FOR_maximum_warnings "-Werror -Weverything -Wno-c++98-compat -Wno-c++98-compat-pedantic -Wno-padded"',
        'COMPILER_FLAGS_FOR_maximum_warnings "-Weverything -Wno-c++98-compat -Wno-c++98-compat-pedantic -Wno-padded -Wno-error"',
    ),
    # 6. The macOS 26 SDK's CoreAudioTypes.framework now exposes a global C
    #    `AudioBuffer` typedef that collides with `juce::AudioBuffer` in the AU
    #    plugin wrapper (built inside `namespace juce`, using the unqualified name).
    #    Fully qualify it.
    (
        ROOT / "modules/JUCE/modules/juce_audio_plugin_client/AU/juce_AU_Wrapper.mm",
        "void processBlock (AudioBuffer<float>& buffer, MidiBuffer& midiBuffer) noexcept",
        "void processBlock (juce::AudioBuffer<float>& buffer, MidiBuffer& midiBuffer) noexcept",
    ),
]


def main() -> int:
    applied = 0
    skipped = 0
    missing = 0
    for path, old, new in PATCHES:
        if not path.exists():
            print(f"MISSING (submodule not checked out?): {path}", file=sys.stderr)
            missing += 1
            continue
        text = path.read_text()
        if new in text:
            skipped += 1
            continue
        if old not in text:
            print(f"WARN: expected old text not found in {path} -- skipping "
                  f"(submodule commit may have changed; check manually)", file=sys.stderr)
            continue
        path.write_text(text.replace(old, new, 1))
        print(f"patched: {path.relative_to(ROOT)}")
        applied += 1
    print(f"==> patch_juce_arm64.py: {applied} applied, {skipped} already applied, "
          f"{missing} files missing")
    if missing:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
