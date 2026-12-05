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
- [x] **`src/rw/RwHelper.cpp` (Lines 108–143):** `PushRendergroup` / `PopRendergroup` GLAD-only KHR_debug markers (`GLAD_GL_KHR_debug`, `glPushDebugGroup`, `GL_DEBUG_SOURCE_APPLICATION`, `glPopDebugGroup`) wrapped in `#ifndef IOS` (iOS GLES has no GLAD loader); `name` is `(void)`-cast on iOS. `GLAD_GL_` occurs nowhere else under `src/`.
- [x] **CI status:** `src/audio/` now compiles cleanly on `macos-latest`; the build proceeded to `src/rw/RwHelper.cpp` (GLAD debug-marker errors, fixed above).
- [x] **`.github/workflows/ios-build.yml`:** Updated workflow to check `[ -s cmake/ios/librw-ios.patch ]` before applying `cmake/ios/librw-ios.patch`, cross-compile static `arm64` `mpg123` into `$RUNNER_TEMP/mpg123-ios`, pass `-DREVC_IOS_MPG123_ROOT`, and removed all non-iOS workflow `.yml` files.

## 5. Next Immediate Actions (Execute Strictly in Order)
1. **Complete `src/skel/ios.mm`:** Read ONLY `src/skel/platform.h` (lines 1–120). Replace assumed `OS_*`/`OSET_*` calls in `src/skel/ios.mm` with the exact `ps*` platform functions and `RsEventHandler` loop. Update `PORT_HANDOFF.md` & `CHANGELOG.md`.
2. **Hook Touch Controls in `src/core/Pad.cpp`:** Read ONLY `src/core/Pad.cpp` (lines 1703–1800). Add `#if defined(IOS)` block inside `CPad::UpdatePads` mapping `IOS_GetPad*` states to `pad.NewState`. Update `PORT_HANDOFF.md` & `CHANGELOG.md`.
3. **Create Cloud Build Workflow (`.github/workflows/ios-build.yml`):** Create workflow running on `macos-latest` (on push to `miami` and `workflow_dispatch`), checking out submodules recursively, building `reVC` for iOS `arm64` (`CODE_SIGNING_ALLOWED=NO`), packaging `Payload/reVC.app` into `reVC-iOS.ipa`, and uploading as an artifact. Update `PORT_HANDOFF.md` & `CHANGELOG.md`.
4. **Re-run CI after the `src/rw/RwHelper.cpp` GLAD guard:** push and confirm `src/rw/RwHelper.cpp` compiles; the next expected desktop-GL leftovers are other GLAD / desktop-only GL calls in `src/rw/` and `src/renderer/` (`GLAD_GL_` currently exists only in `RwHelper.cpp`). Guard each with `#ifndef IOS` as it surfaces. Update `PORT_HANDOFF.md` & `CHANGELOG.md`.
5. **Re-run CI and continue past `src/audio/`:** push and confirm the `ios-build` workflow now compiles all of `src/audio/`; the next expected failures are remaining desktop OpenAL/OpenGL assumptions outside `src/audio/`. Update `PORT_HANDOFF.md` & `CHANGELOG.md`.
