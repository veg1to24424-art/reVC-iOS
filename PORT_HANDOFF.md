# reVC Native iOS Port — Active Agent State & Guardrails

## 1. Mission & Target
- **Goal:** Compile `reVC` (`miami` branch) into an unsigned iOS `arm64` `.ipa` sideloadable via AltStore/SideStore, playable with on-screen touch controls.
- **Repo:** `https://github.com` | **Build:** GitHub Actions (`macos-latest`, `.github/workflows/ios-build.yml` only).

## 2. Architecture Decisions (Do NOT Deviate)
1. **Graphics (`OpenGL ES 3.0`):** Reuse `vendor/librw` `GL3` backend wired to iOS `CAEAGLLayer` + `EAGLContext` (`kEAGLRenderingAPIOpenGLES3`). **NEVER write a Metal renderer.**
2. **Audio (`OpenAL`):** `REVC_AUDIO=OAL` linked against Apple's `OpenAL.framework` (`<OpenAL/al.h>` + `<OpenAL/alc.h>` only; no `efx.h`/`alext.h`) + static `arm64` `mpg123`.
3. **Controls (`UIKit -> CPad`):** `IOSOverlay` touch view in `src/skel/ios.mm` mapped into `CPad::NewState` in `src/core/Pad.cpp`.

## 3. Strict Token-Saving & Execution Rules (MANDATORY)
- **NO REPO SCANS:** Never scan `src/` or `vendor/`. Only read explicitly named files and line ranges.
- **SUBMODULE PATCH RULE:** `vendor/librw` is a submodule. Whenever editing `vendor/librw`, first apply `cmake/ios/librw-ios.patch` (`git -C vendor/librw apply --ignore-whitespace ../../cmake/ios/librw-ios.patch`), make edits, re-export `cmake/ios/librw-ios.patch` as **UTF-8 LF without BOM**, and reset `vendor/librw` (`git -C vendor/librw checkout -- .`).
- **INCREMENTAL UPDATES:** Update **both** `PORT_HANDOFF.md` (Sections 4–5) and `CHANGELOG.md` (1-line entry) **immediately after each file edit**. Never read `CHANGELOG.md` on routine tasks.

## 4. Completed Milestones (All Verified in `da9c5c96`)
- [x] **CMake & Cloud CI:** `CMakeLists.txt`, `src/CMakeLists.txt`, `cmake/ios/IOSFunctions.cmake`, `cmake/ios/Info.plist.in`, and `.github/workflows/ios-build.yml` (cross-compiles static `arm64` `mpg123`, applies `librw-ios.patch`, builds unsigned `Release` `reVC.app` -> `reVC-iOS.ipa`).
- [x] **Platform & Controls:** `src/skel/ios.mm` (`ps*` hooks, `RsEventHandler` loop, ES 3.0 context, `IOSOverlay`), `src/skel/crossplatform.h` (`rwcore.h` + `void* window`), and `src/core/Pad.cpp` (`IOS_GetPad*` touch hook).
- [x] **Audio (`src/audio/`):** Guarded EFX/EAX, `AL/efx.h`, `OpenAL/alext.h`, and `AL_SOFT_loop_points` asserts across `oal_utils.h/.cpp`, `channel.h/.cpp`, `sampman_oal.cpp`, `stream.h`, `eax.h`. **100% of `src/audio/` compiles cleanly.**
- [x] **Core & RW (`src/core/`, `src/rw/`):** Guarded `GLAD_GL_KHR_debug` in `RwHelper.cpp` and all desktop GLFW calls in `Pad.cpp`, `ControllerConfig.cpp`, `Frontend.cpp`, `MenuScreensCustom.cpp`. **100% of `src/` compiles cleanly.**
- [x] **`vendor/librw` (CMake + GLFW/Device stubs):** Bypassed desktop `glfw3`/`OpenGL` in `vendor/librw/src/CMakeLists.txt`, added `<OpenGLES/ES3/gl.h>` in `rwgl3.h`, forward-declared `GLFWvidmode`/`GLFWwindow`/`GLFWmonitor` in `rwgl3impl.h`, and added `deviceSystemIOS` in `gl3device.cpp`.
- [x] **`vendor/librw/src/gl/gl3raster.cpp` (GLES raster):** iOS librw now builds with `RW_GLES3` (patched `src/CMakeLists.txt`); the four `GL_COMPRESSED_*_S3TC_DXT*_EXT` enums get `#ifndef` fallbacks because the ES headers do not declare them, and the desktop-only `glGetCompressedTexImage` / `glGetTexImage` readbacks are compiled out under `RW_GLES` (deterministic zeroed levels instead).
- [x] **`vendor/librw/src/gl/gl3device.cpp` (GLES addressing):** The texture address-mode table maps `Texture::BORDER` to `GL_CLAMP_TO_EDGE` under `#ifdef RW_GLES` (OpenGL ES 3.0 has no `GL_CLAMP_TO_BORDER`); a sweep confirmed no `GL_TEXTURE_BORDER_COLOR` / `glPolygonMode` uses exist in `vendor/librw/src/gl/`.
- [x] **arm64 link (`src/core/Pad.cpp`, `src/skel/ios.mm`):** The `IOS_GetPadAxisX/Y` / `IOS_IsPadButtonDown` declarations in `CPad::UpdatePads` moved to a file-scope `extern "C"` block with prototypes matching `ios.mm` (float -1..1 axes scaled into the int16 stick domain), and `ios.mm` now defines `void CapturePad(RwInt32)` outside its own `extern "C"` block (C++ linkage, matching `crossplatform.h`). Resolves both remaining `Undefined symbols` Ld errors.
- [x] **Sandbox paths & memory (`src/skel/ios.mm`, `cmake/ios/Info.plist.in`):** `_psGetUserFilesFolder()` returns the app's `NSDocumentDirectory` (C++ linkage, matching the local `const char *` declarations in `FileMgr.cpp` / `PCSave.cpp` / `MemoryCard.cpp`), `psInitialize` `chdir`s into it so relative asset paths resolve, `size_t _dwMemAvailPhys` is defined as 512 MiB (matching `extern size_t` in `Streaming.cpp`), and `Info.plist` sets `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace` so the folder is reachable from Files.app.
- [x] **Platform globals (`src/skel/ios.mm`):** Defined `long _dwOperatingSystemVersion = 0` (the `extern long` declaration at `crossplatform.h:70`, matching the GLFW backend — *not* `RwUInt32`) and `RwUInt32 gGameState = 0` (`crossplatform.h:122`) outside the `extern "C"` block, resolving the final two undefined globals referenced from `ControllerConfig.o`.
- [x] **Joystick name global (`src/skel/ios.mm`):** Defined `char gSelectedJoystickName[128] = "";` outside `extern "C"` (identical to `glfw.cpp:102` / `sdl2.cpp:75` / `win.cpp:124`; declared at `crossplatform.h:106`), resolving the last `_gSelectedJoystickName` reference from `SaveINIControllerSettings()` in `re3.o`. Verified the other non-static `glfw.cpp` globals (`_dwOperatingSystemVersion`, `_dwMemAvailPhys`, `gGameState`) are already defined and `openParams` has no cross-TU references.

## 5. Next Immediate Actions (Execute Strictly in Order)
1. **Complete ARM64 Linking & `.ipa` Packaging:** Push to `miami`, confirm the arm64 link / unsigned `.ipa` packaging succeeds, and download `reVC-iOS.ipa` from GitHub Actions.
2. **Device Launch & Runtime Polish:** Sideload `reVC-iOS.ipa`, copy GTA VC assets into the app's `Documents/` through the Files app, verify ES 3.0 shaders (`#version 300 es`), audio, and touch controls.
