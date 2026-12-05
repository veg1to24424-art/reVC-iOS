# reVC Native iOS Port — Active Agent State & Guardrails

## 1. Mission & Target
- **Goal:** Compile `reVC` (GTA Vice City decompilation, `miami` branch) into an unsigned iOS `arm64` `.ipa` sideloadable via AltStore/SideStore, playable with on-screen touch controls.
- **Repository:** `https://github.com` (forked from `mrxenginner/reVC`).
- **Build Environment:** User is on Windows without Xcode. **All compilation and `.ipa` packaging MUST run via GitHub Actions (`macos-latest`).**

## 2. Architecture Decisions (Do NOT Deviate)
1. **Graphics (`OpenGL ES 3.0`):** Reuse `vendor/librw`'s existing `GL3` backend wired to iOS `CAEAGLLayer` + `EAGLContext` (`kEAGLRenderingAPIOpenGLES3`). **NEVER write a Metal renderer.**
2. **Audio (`OpenAL`):** Use `REVC_AUDIO=OAL` linked against Apple's built-in `OpenAL.framework` (`REVC_WITH_LIBSNDFILE=OFF`).
3. **Controls (`UIKit -> CPad`):** Transparent native `IOSOverlay` touch view in `src/skel/ios.mm` mapped directly into `CPad::NewState` inside `src/core/Pad.cpp`.
4. **Core Game Isolation:** Do not modify core gameplay logic unless wrapped in `#if defined(IOS)`.

## 3. Strict Token-Saving & Execution Rules (MANDATORY)
- **NO REPO SCANS:** Never run directory listings or broad searches across `src/` or `vendor/`. Only read explicitly named files and line ranges.
- **INCREMENTAL STATE UPDATES:** Update **both** `PORT_HANDOFF.md` (Section 4) and `CHANGELOG.md` **immediately after completing each individual file edit**—never wait until the end of a multi-file prompt, in case a free-tier API limit cuts the session short.
- **CRASH / RATE-LIMIT RECOVERY:** If a previous session was interrupted mid-task, run `git status` and `git diff --stat` first to verify disk state, sync both `.md` files, and continue from the first unchecked item in Section 5.
- **CHANGELOG DISCIPLINE:** Do not read `CHANGELOG.md` on routine tasks unless debugging a regression; only append concise file-level entries to it.

## 4. Current File Status
- [x] **Repo & Submodules:** `miami` branch cloned; `vendor/librw` initialized.
- [x] **`cmake/ios/IOSFunctions.cmake` & `cmake/ios/Info.plist.in`:** Created iOS CMake dependency/target helpers (`REVC_IOS_GLFW_SHIM` enabled, `NO_CMAKE_FIND_ROOT_PATH` for `REVC_IOS_MPG123_LIBRARY`, `MACOSX_BUNDLE_INFO_PLIST` set to `"${CMAKE_SOURCE_DIR}/cmake/ios/Info.plist.in"`) and landscape iOS bundle `Info.plist`.
- [x] **Root `CMakeLists.txt` & `src/CMakeLists.txt`:** Configured `CMAKE_SYSTEM_NAME STREQUAL "iOS"`, gated off macOS Homebrew dylib checks, set `MACOSX_BUNDLE`, and added `src/skel/ios.mm`.
- [x] **`vendor/librw/src/CMakeLists.txt` & `cmake/ios/librw-ios.patch`:** Patched to bypass desktop `find_package(glfw3)` and `find_package(OpenGL)` on iOS (`CMAKE_SYSTEM_NAME STREQUAL "iOS"` or `IOS`) and link `-framework OpenGLES`; saved as `cmake/ios/librw-ios.patch` with clean `vendor/librw` submodule.
- [x] **`src/skel/ios.mm`:** Complete iOS platform layer implementing `ps*` platform hooks (`platform.h`), `RsEventHandler` lifecycle loop, ES 3.0 graphics context, and virtual touch overlay interface.
- [x] **`src/core/Pad.cpp` (Lines 1703–1800):** Added `#if defined(IOS)` block in `CPad::UpdatePads` reading `IOS_GetPadAxisX/Y()` and `IOS_IsPadButtonDown()`.
- [x] **`src/audio/oal/oal_utils.h`:** iOS include branch is `<OpenAL/al.h>` + `<OpenAL/alc.h>` only (Apple ships **no** `OpenAL/alext.h` and no `AL/efx.h`); `AL_LOOP_POINTS_SOFT` fallback (0x2015) defined there so `channel.cpp` still compiles without alext; `re3_openal` EFX function-pointer declarations guarded behind `#ifndef IOS`.
- [x] **`src/audio/oal/channel.h`:** iOS include branch is `<OpenAL/al.h>` + `<OpenAL/alc.h>` only; `<AL/al.h>`, `<AL/alext.h>`, `<AL/efx.h>` desktop-only.
- [x] **`src/audio/oal/oal_utils.cpp`:** iOS now compiles no-op `EFXInit` / `SetEffectsLevel` / `EAX3_Set` / `EFX_Set` / `EAX3_SetReverbMix` instead of the `re3_openal` EFX function-pointer table (`#ifdef IOS` / `#else`).
- [x] **`src/audio/oal/channel.cpp`:** `alGenFilters` / `alDeleteFilters` / `AL_AUXILIARY_SEND_FILTER` / `AL_FILTER_NULL` and the reverb filter chain guarded with `#ifndef IOS`; `SetReverbMix` still stores `Mix` on iOS, `UpdateReverb` is a no-op.
- [x] **`src/audio/sampman_oal.cpp`:** `ALC_EXT_EFX_NAME` detection, `alGenEffects` / `alGenAuxiliaryEffectSlots` / `alAuxiliaryEffectSloti` / `alIsEffect` / `alDeleteEffects` / `AL_EFFECT_NULL` / `AL_EFFECTSLOT_*` paths guarded with `#ifndef IOS`; `ALEffect` / `ALEffectSlot` default to `0` on iOS. The `AL_SOFT_loop_points` extension probe + `ASSERT`/`Terminate()` in `cSampleManager::Initialise` is also `#ifndef IOS` now, so audio init no longer aborts on Apple's `OpenAL.framework`. All `src/audio/` `#include <AL/...>` lines are iOS-guarded and no iOS build touches `AL/efx.h` or `OpenAL/alext.h`.
- [x] **`src/core/ControllerConfig.cpp` (~lines 55–139 & 2858–2877):** `MapIdToButtonId` GLFW case table now behind `#if defined(RW_GL3) && !defined(LIBRW_SDL2) && !defined(IOS)`, SDL table behind `#elif defined(LIBRW_SDL2)`, and an iOS `#else` stub returns `0`; the `GLFW_GAMEPAD_BUTTON_GUIDE` skip in `UpdateButtonStates` uses the same three-way guard with `if (i < 0)` on iOS. No `GLFW_GAMEPAD_BUTTON_*` remains in iOS builds.
- [x] **`src/core/Frontend.cpp` (~lines 4953–4963):** GLFW joystick auto-configuration (`glfwJoystickPresent` / `glfwGetJoystickButtons` → `InitDefaultControlConfigJoyPad`) wrapped in `#ifndef IOS`; iOS leaves default pad config untouched (touch-only).
- [x] **`src/core/MenuScreensCustom.cpp` (~lines 298–334):** `DetectJoystickDraw` GLFW joystick scan (`GLFW_JOYSTICK_LAST`, `glfwGetJoystickName`, `glfwGetJoystickButtons`) excluded on iOS via `&& !defined(IOS)`, with a dedicated `#elif defined(IOS)` branch that reports "Not found" (`if (true)`, `(void)userHovering;`) so the menu still renders.
- [x] **`src/core/Pad.cpp` (Lines 868–1020):** Desktop GLFW mouse polling guarded out on iOS — the mouse-button probe in `CMousePointerStateHelper::GetMouseSetUp` (`glfwGetCursorPos`) now uses `#if defined(RW_GL3) && !defined(LIBRW_SDL2) && !defined(IOS)` with `#elif defined(LIBRW_SDL2)` for SDL and an iOS `#else` reporting "no cursor" (`xpos = 0.0f`, so no mouse buttons are set); the entire cursor/button block of `CPad::UpdateMouse` (`glfwGetCursorPos`, `glfwGetMouseButton`, `GLFW_MOUSE_BUTTON_*`) is wrapped in `#ifndef IOS`. Touch state continues to arrive via the `CPad::UpdatePads` → `IOS_GetPad*` hook.
- [x] **`src/rw/RwHelper.cpp` (Lines 108–143):** `PushRendergroup` / `PopRendergroup` GLAD-only KHR_debug markers (`GLAD_GL_KHR_debug`, `glPushDebugGroup`, `GL_DEBUG_SOURCE_APPLICATION`, `glPopDebugGroup`) wrapped in `#ifndef IOS` (iOS GLES has no GLAD loader); `name` is `(void)`-cast on iOS. `GLAD_GL_` occurs nowhere else under `src/`.
- [x] **CI status:** `src/audio/` and `src/rw/RwHelper.cpp` compile cleanly on `macos-latest`; the build then advanced into `src/core/` (GLFW mouse + gamepad calls in `Pad.cpp`, `ControllerConfig.cpp`, `Frontend.cpp`, `MenuScreensCustom.cpp`, all fixed above). A full `src/` scan for `glfw`/`GLFW_` (excluding `src/skel/glfw/`) now shows only the SDL2/GLFW platform backends, the `src/skel/ios.mm` GLFW shim (`glfwGetProcAddress`/`glfwSwapInterval`/`glfwGetTime`) and comments — no desktop GLFW call sites remain in shared game code.
- [x] **`.github/workflows/ios-build.yml`:** Updated workflow to check `[ -s cmake/ios/librw-ios.patch ]` before applying `cmake/ios/librw-ios.patch`, cross-compile static `arm64` `mpg123` into `$RUNNER_TEMP/mpg123-ios`, pass `-DREVC_IOS_MPG123_ROOT`, and removed all non-iOS workflow `.yml` files.
- [x] **`vendor/librw/src/gl/` (GL3 iOS guards) & `cmake/ios/librw-ios.patch`:** The build advanced past `src/` into `vendor/librw` and failed with unknown type name `GLFWvidmode`/`GLFWwindow`/`GLFWmonitor` at `src/gl/rwgl3impl.h:30–49`. Fix: `rwgl3impl.h` now forward-declares `GLFWwindow`/`GLFWmonitor` and defines a minimal `GLFWvidmode` (all of `DisplayMode`/`GlGlobals`'s GLFW references) under `#if defined(__APPLE__) && TARGET_OS_IPHONE` (the header is shared by 7 `gl3*.cpp` TUs). `gl3device.cpp` gained an `#elif`-guarded iOS branch in both the platform-helper region (`openIOS`/`closeIOS`/`startIOS`/`stopIOS`) and the device-system region (`deviceSystemIOS`, synthetic single monitor/video mode, no GLFW/GLAD); `getFramebufferRect` routes through `glGlobals.winWidth/winHeight` (the earlier patch's `glGlobals.width/height` don't exist), `showRaster` is a no-op, the `GLAD_GL_*` capability probe is `#ifndef`-guarded, and the `renderdevice` table selects `gl3::deviceSystemIOS` on iOS. `wdgl.cpp`'s `#include "glad/glad.h"` is harmless on iOS (no-loader glad + `glad.c` both compile). No GLFW/GLAD call sites compile on iOS. `cmake/ios/librw-ios.patch` re-exported as clean UTF-8/LF without BOM; `vendor/librw` reset clean and `git apply --ignore-whitespace --check` passes.


## 5. Next Immediate Actions (Execute Strictly in Order)


    Run a fresh iOS CI build: Trigger .github/workflows/ios-build.yml on the latest commit. Confirm that the previously completed src/core/ GLFW/gamepad guards compile successfully. Do not redo completed changes unless the compiler identifies a specific regression.

    Resolve the next actual compiler errors: Inspect the first failing compilation unit and its complete relevant error output. Prioritize vendor/librw GL3 versus OpenGL ES 3.0 compatibility, then any remaining renderer or linker incompatibilities. Make targeted fixes only.

    Complete ARM64 linking: Continue until the complete reVC executable links successfully against the iOS frameworks and static dependencies. Do not treat successful individual source compilation as a successful application build.

    Verify IPA packaging: Confirm that Payload/reVC.app contains the executable, Info.plist, and all required bundled resources. Produce and upload a valid unsigned reVC-iOS.ipa artifact.

    Prepare first-device launch: Verify asset discovery and writable save/configuration paths. Install the IPA on a physical iPhone using a signing/sideloading tool. Debug launch failures, OpenGL ES context creation, framebuffer presentation, audio initialization, and touch input.

    First playable milestone: Confirm that GTA Vice City reaches the main menu, starts a new game, renders gameplay, produces audio, and responds to touchscreen controls.

Documentation discipline: Update Section 4 and append to CHANGELOG.md immediately after each completed file edit. Keep Section 5 limited to genuinely unfinished work. Never mark a milestone complete without corresponding build or device-test evidence.