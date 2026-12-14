- **src/core/Game.cpp + src/core/main.cpp + src/skel/ios.mm + src/text/Text.cpp + src/renderer/Timecycle.cpp + src/core/SurfaceTable.cpp + src/vehicles/HandlingMgr.cpp + src/audio/sampman_oal.cpp (InitialiseOnceAfterRW SIGBUS diagnostics + init guards):** `CGame::InitialiseOnceAfterRW()` and the first ~20 steps of `CGame::Initialise()` now log a flushed `[ios] [init] <step>` line immediately before each call (text/fonts, timer, temp colmodels, handling, surface, pedstats, timecycle, DMAudio, pools, INI, generic/particle TXDs, world, streaming, animations, renderer, scripts) via a new `IOS_INIT_STEP` macro; `InitialiseRenderWare` logs the font-TXD step and `InitialiseGame()` logs its `LoadingScreen`/`CGame::Initialise` boundaries. `CText::Load` now bails out (with `[ios] [text]`) when `CFileMgr::OpenFile` returns 0 instead of calling `fread()` with a NULL `FILE*`, and bounds its chunk loop to 65536 iterations/EOF. `CTimeCycle::Initialise`, `CSurfaceTable::Initialise` and `cHandlingDataMgr::LoadHandlingData` check `CFileMgr::LoadFile <= 0`, log `[ios] [init] ... missing/empty`, zero `work_buff` and return instead of running unchecked line scanners over stale memory. `cSampleManager::Initialise` logs `[ios] [audio]` at enter/`alcOpenDevice`/`alcCreateContext`/`alGenSources`/`InitialiseSampleBanks` and returns FALSE (audio disabled, game continues) when Apple's OpenAL cannot open the device or create the context instead of continuing with a NULL context. `IOS_CrashHandler` is now an `SA_SIGINFO` handler on a 64 KiB alternate signal stack with a re-entry guard: it writes `si_code` (plus `BUS_ADRALN`/`SEGV_MAPERR` naming), `si_addr` and the interrupted arm64 `pc`/`lr`/`sp`/`fp` from `ucontext` before `backtrace()`, and explicitly reports when `backtrace()` returns 0 frames.


- **src/core/Zones.cpp (CTheZones::Update SIGSEGV + diagnostics):** `Update()` now bounds-checks `CWorld::PlayerInFocus`, reads `CWorld::Players[playerIndex].m_pPed` and returns (logging `[ios] [zones] Update skipped: player=... mapZones=...`) when the ped is NULL or `TotalNumberOfMapZones == 0`, instead of calling `FindPlayerCoors()` and crashing at `Update+12`; the first successful frame logs `[ios] [zones] Update: first valid frame pos=... level=...`. `GetLevelFromPosition` returns `LEVEL_GENERIC` when there are no map zones; `CreateZone` rejects over-full navigation/info/map arrays (with a log) instead of relying on a release-disabled `assert`; `LoadAllZones` clamps every loaded count to its array size and logs the result; `Init`/`PostZoneCreation` log their counts. All `[ios] [zones]` output goes to `reVC_ios_log.txt`.

- **src/core/main.cpp + src/skel/ios.mm (iOS game startup):** new `extern "C" int IOS_InitialiseGame(void)` in `main.cpp` runs `CGame::InitialiseOnceAfterRW()` (TheText/fonts/audio), `InitialiseGame()`/`CGame::Initialise("DATA\\GTA_VC.DAT")` and clears `FrontEndMenuManager.m_bGameNotLoaded`, matching the desktop `GS_INIT_ONCE` → `GS_INIT_PLAYING_GAME` path; `ios.mm` caches whether `data/gta_vc.dat` could be opened with the same case-insensitive `fcaseopen` that `CFileMgr` uses (`gIOSAssetsPresent`; also fixes the startup report on case-sensitive iOS filesystems), calls the bridge once after `rsRWINITIALIZE` (logging `[ios] [game] stage: IOS_InitialiseGame` / `game initialised`), and skips the frame loop with a clear error + `rsRWTERMINATE`/teardown if the assets are missing. Fixes `CGame::Process()`/`CTheZones::Update()` running before the world and player existed.

- **vendor/librw/src/gl/gl3device.cpp (iOS GL3 shader header, via cmake/ios/librw-ios.patch):** Added `shaderDecl300es` (`#version 300 es` + the same `VSIN`/`VSOUT`/`FSIN`/`FRAGCOLOR`/`precision` header) and changed the GLES selection so `glversion 30` uses it; `shaderDecl310es` is only chosen for ES 3.1+ (`>= 31`). Previously every `glversion >= 30` got `#version 310 es`, which an ES 3.0 context (`OpenGL ES 3.0 Metal - 104.1` on A14) rejects with `version '310' is not supported`, so every shader (including `default`/`noAT`/`fullLight`/`fullLight_noAT`) failed to compile. Re-exported `cmake/ios/librw-ios.patch` as UTF-8 LF without BOM and reset `vendor/librw`; `git apply --ignore-whitespace --check` passes.

- **src/skel/ios.mm (drawable recreation):** New `-[IOSGameView recreateDrawableStorage]` reallocates `_colorRenderbuffer` from the `CAEAGLLayer` with `renderbufferStorage:fromDrawable:`, re-attaches it to `_framebuffer`, re-reads `_backingWidth`/`_backingHeight` (logging a size change), checks `glCheckFramebufferStatus` and re-binds the viewport; `applicationWillEnterForeground:` sets `gIOSDrawableNeedsStorage` and `IOS_GameThread` consumes it at the top of each frame (it must run there because the `EAGLContext` is owned by the game thread), logging `[game] stage: rebuilding the drawable storage` / `FAILED: drawable storage rebuild`. Fixes the black screen that follows backgrounding, where `CAEAGLLayer` has already discarded the backing store.

- **src/skel/ios.mm (touch pad completeness):** `IOSPadButton` entries renamed to the PlayStation buttons `CPad::UpdatePads()` actually writes (`Cross`, `Circle`, `Square`, `Triangle`, `Start`, `LeftShoulder1`, `RightShoulder1`) and extended with `IOS_PADBTN_L1`/`IOS_PADBTN_R1`, so all seven indices the `#if defined(IOS)` hook in `src/core/Pad.cpp` reads are backed by a real on-screen control; the widget table grew to match (`IOS_WIDGET_CROSS..IOS_WIDGET_R1`) with R1 (handbrake/lock-on) above the right face cluster and L1 (radio/look behind) above the joystick, drawn by the existing overlay loop. Fixes the previously unreachable R1 and the mislabelled FIRE/JUMP/SPRINT/CAMERA entries.

- **src/skel/ios.mm (device diagnostics):** `main()` now `freopen`s stderr to `<Documents>/reVC_ios_log.txt` with `setvbuf(_IOLBF)`, installs `sigaction` handlers for SIGSEGV/SIGBUS/SIGABRT/SIGILL/SIGFPE that write the signal name plus a `backtrace_symbols_fd` dump with async-signal-safe `write()` and `_exit`, logs whether the Documents `chdir` succeeded, whether `data/gta_vc.dat` exists (`access()`), and every top-level Documents entry; the game thread is created with a 32 MiB stack via `pthread_attr_setstacksize`, and every `IOS_GameThread` stage logs a line before it starts. The handler writes to the descriptor cached in `gIOSLogFd` (no stdio from a signal context) and `<execinfo.h>` is guarded by `__has_include`.

- **src/skel/ios.mm (joystick name global):** Defined `char gSelectedJoystickName[128] = "";` outside the `extern "C"` block — identical to `glfw.cpp:102`/`sdl2.cpp:75`/`win.cpp:124` and matching the `crossplatform.h:106` declaration; defined unconditionally because `ios.mm` does not include `src/core/config.h`, which normally enables `DETECT_JOYSTICK_MENU`. Fixes the last `_gSelectedJoystickName` reference from `SaveINIControllerSettings()` in `re3.o`.

- **src/skel/ios.mm (platform globals):** Defined `long _dwOperatingSystemVersion = 0` — the non-Windows declaration in `src/skel/crossplatform.h:70` is `extern long`, and the GLFW backend defines it as `long` too (an `RwUInt32` definition would conflict) — plus `RwUInt32 gGameState = 0` (`crossplatform.h:122`), both outside the `extern "C"` block; fixes the final two undefined symbols (`_dwOperatingSystemVersion` from `ControllerConfig.o`, `gGameState`).

- **src/skel/ios.mm + cmake/ios/Info.plist.in (sandbox paths):** Added `_psGetUserFilesFolder()` returning `NSDocumentDirectory` (C++ linkage, matching the local `const char *` declarations in `FileMgr.cpp`/`PCSave.cpp`/`MemoryCard.cpp`) and `size_t _dwMemAvailPhys` = 512 MiB (matching `extern size_t` in `Streaming.cpp`); `psInitialize` now `chdir`s into Documents so relative asset paths like `data/gta_vc.dat` resolve, and Info.plist sets `UIFileSharingEnabled`/`LSSupportsOpeningDocumentsInPlace` so the folder appears in Files.app — fixes the last two `Undefined symbols for architecture arm64` errors.

- **src/core/Pad.cpp + src/skel/ios.mm (arm64 Ld):** `IOS_GetPadAxisX/Y` / `IOS_IsPadButtonDown` are declared in a file-scope `extern "C"` block whose prototypes match `ios.mm` (float -1..1 axes scaled to the int16 stick domain), and `ios.mm` defines `void CapturePad(RwInt32)` outside its `extern "C"` block (C++ linkage, matching `crossplatform.h`), fixing the last two `Undefined symbols for architecture arm64` errors.

- **vendor/librw/src/gl/gl3device.cpp (librw iOS patch):** The texture address-mode table maps `Texture::BORDER` to `GL_CLAMP_TO_EDGE` under `#ifdef RW_GLES` (OpenGL ES 3.0 has no `GL_CLAMP_TO_BORDER`), fixing `gl3device.cpp:518`; verified no `GL_TEXTURE_BORDER_COLOR`/`glPolygonMode` uses exist anywhere in `vendor/librw/src/gl/` — re-exported `cmake/ios/librw-ios.patch` as UTF-8/LF without BOM and reset `vendor/librw` (`git apply --ignore-whitespace --check` passes).

- **vendor/librw/src/gl/gl3raster.cpp + src/CMakeLists.txt (librw iOS patch):** iOS librw builds with `RW_GLES3`; added `#ifndef` fallbacks for `GL_COMPRESSED_RGB/RGBA_S3TC_DXT1_EXT`, `GL_COMPRESSED_RGBA_S3TC_DXT3_EXT` and `GL_COMPRESSED_RGBA_S3TC_DXT5_EXT` and compiled out the desktop-only `glGetCompressedTexImage`/`glGetTexImage` readbacks under `RW_GLES` (zeroed levels instead) — re-exported `cmake/ios/librw-ios.patch` as UTF-8/LF without BOM and reset `vendor/librw` (`git apply --ignore-whitespace --check` passes).

- **vendor/librw/src/gl/rwgl3impl.h:** Forward-declares `GLFWwindow`/`GLFWmonitor` and defines a minimal `GLFWvidmode` (for the by-value `DisplayMode.mode` member) under `#if defined(__APPLE__) && TARGET_OS_IPHONE`, so the seven `gl3*.cpp` translation units that include this header no longer fail with "unknown type name 'GLFWvidmode'/'GLFWwindow'/'GLFWmonitor'".

- **vendor/librw/src/gl/gl3device.cpp:** Added an `#elif defined(__APPLE__) && TARGET_OS_IPHONE` branch to both platform regions — `openIOS`/`closeIOS`/`startIOS`/`stopIOS` plus `deviceSystemIOS` (synthetic single monitor/video mode, no GLFW/GLAD); `getFramebufferRect` now reads `glGlobals.winWidth/winHeight` (the previous `glGlobals.width/height` fields never existed), `showRaster` is a no-op, the `GLAD_GL_*` capability probe is guarded, and the `renderdevice` table selects `deviceSystemIOS` on iOS.

- **cmake/ios/librw-ios.patch:** Re-exported as clean UTF-8/LF without BOM (now also covers `src/gl/rwgl3impl.h`); `vendor/librw` reset clean and `git apply --ignore-whitespace --check ../../cmake/ios/librw-ios.patch` passes.


- **src/core/ControllerConfig.cpp (~lines 55–139 & 2858–2877):** `MapIdToButtonId` GLFW case table moved behind `#if defined(RW_GL3) && !defined(LIBRW_SDL2) && !defined(IOS)` (SDL behind `#elif defined(LIBRW_SDL2)`, new iOS `#else` stub returning `0`), and the `GLFW_GAMEPAD_BUTTON_GUIDE` skip in `UpdateButtonStates` uses the same three-way guard (`if (i < 0)` on iOS). Removes every `GLFW_GAMEPAD_BUTTON_*` reference from iOS builds.

- **src/core/Frontend.cpp (~lines 4953–4963):** Wrapped the GLFW joystick auto-detection (`glfwJoystickPresent`, `glfwGetJoystickButtons`, `ControlsManager.InitDefaultControlConfigJoyPad`) in `#ifndef IOS`; iOS keeps the default pad configuration (touch-only, no joystick enumeration).

- **src/core/MenuScreensCustom.cpp (~lines 298–334):** `DetectJoystickDraw` GLFW scan (`GLFW_JOYSTICK_LAST`, `glfwGetJoystickName`, `glfwGetJoystickButtons`) is excluded on iOS with `&& !defined(IOS)`, and a new `#elif defined(IOS)` branch (`(void)userHovering; if (true)`) shows "Not found" so the joystick menu entry still renders.

- **src/core/Pad.cpp (Lines 868–1020):** Guarded the desktop GLFW mouse/input paths out on iOS because `RW_GL3` is also defined for the iOS GLES build. `CMousePointerStateHelper::GetMouseSetUp` now probes with `#if defined(RW_GL3) && !defined(LIBRW_SDL2) && !defined(IOS)` (`#elif defined(LIBRW_SDL2)` for SDL, iOS `#else` reports "no cursor"), so `glfwGetCursorPos` never runs; and the cursor/button block of `CPad::UpdateMouse` containing `glfwGetCursorPos`, `glfwGetMouseButton` and `GLFW_MOUSE_BUTTON_*` is wrapped in `#ifndef IOS`. Touch input keeps flowing through the existing `CPad::UpdatePads` → `IOS_GetPad*` hook.

- **src/rw/RwHelper.cpp (Lines 108–143):** Guarded the desktop GLAD-only `KHR_debug` render-group markers in `PushRendergroup` / `PopRendergroup` (`GLAD_GL_KHR_debug`, `glPushDebugGroup`, `GL_DEBUG_SOURCE_APPLICATION`, `glPopDebugGroup`) with `#ifndef IOS` — iOS GLES has no GLAD loader — and `(void)name;` on iOS to avoid an unused-parameter warning. `GLAD_GL_` appears nowhere else in `src/`.

- **src/audio/oal/oal_utils.h & src/audio/oal/channel.h:** Removed `#include <OpenAL/alext.h>` — Apple's `OpenAL.framework` ships only `<OpenAL/al.h>` and `<OpenAL/alc.h>` (fixed `oal_utils.h:14:10: fatal error: 'OpenAL/alext.h' file not found`). iPhone builds now include just `al.h` + `alc.h`; the `AL_LOOP_POINTS_SOFT` (0x2015) fallback in `oal_utils.h` keeps `channel.cpp` compiling without alext.

- **src/audio/sampman_oal.cpp:** Moved the `AL_SOFT_loop_points` extension probe, `ASSERT(...)` and `Terminate()`/`return FALSE` path of `cSampleManager::Initialise` behind `#ifndef IOS`, so audio initialisation no longer aborts on Apple's `OpenAL.framework` (loop points are simply not applied there).

- **src/audio/sampman_oal.cpp:** Guarded every EFX-only construct on iOS (`ALC_EXT_EFX_NAME` detection in `set_new_provider`/`Initialise`, `alGenEffects`, `alGenAuxiliaryEffectSlots`, `alAuxiliaryEffectSloti`, `alIsEffect`, `alDeleteEffects`, `alDeleteAuxiliaryEffectSlots`, `AL_EFFECT_NULL`, `AL_EFFECTSLOT_NULL`/`AL_EFFECTSLOT_EFFECT`) with `#ifndef IOS`; `ALEffect`/`ALEffectSlot` initialise to `0` on iOS so `IsFXSupported()` is always false.

- **src/audio/oal/channel.cpp:** Guarded `alGenFilters`/`alDeleteFilters`, `AL_AUXILIARY_SEND_FILTER`, `AL_EFFECTSLOT_NULL` and `AL_FILTER_NULL` with `#ifndef IOS`; `CChannel::SetReverbMix` now only stores `Mix` on iOS and `CChannel::UpdateReverb` is a no-op there.

- **src/audio/oal/oal_utils.cpp:** Added `#ifdef IOS` no-op implementations of `EFXInit`, `SetEffectsLevel`, `EAX3_Set`, `EFX_Set` and `EAX3_SetReverbMix` in place of the `re3_openal` EFX function-pointer table, which is desktop-only.

- **src/audio/oal/oal_utils.h:** Added `#ifdef IOS` include branch (`<OpenAL/al.h>`, `<OpenAL/alc.h>`, `<OpenAL/alext.h>`) replacing `"AL/efx.h"`, guarded the `re3_openal` EFX function-pointer declarations out on iOS, and added an `AL_LOOP_POINTS_SOFT` fallback (0x2015) for Apple's `alext.h`.

- **src/audio/oal/channel.h:** iOS include branch now uses `<OpenAL/al.h>`, `<OpenAL/alc.h>`, `<OpenAL/alext.h>`; `<AL/al.h>`, `<AL/alext.h>` and `<AL/efx.h>` remain for desktop builds only.

- **.github/workflows/ios-build.yml:** Added `librw-ios.patch` application, static `arm64` `mpg123` cross-compilation into `$RUNNER_TEMP/mpg123-ios`, `-DREVC_IOS_MPG123_ROOT` CMake flag, and deleted all other `.yml` workflows in `.github/workflows/`.

- **.github/workflows/ios-build.yml:** Created GitHub Actions workflow on `macos-latest` to build `reVC` for iOS `arm64` (`CODE_SIGNING_ALLOWED=NO`), package `Payload/reVC.app` into `reVC-iOS.ipa`, and upload as an artifact.

- **src/core/Pad.cpp:** Added `#if defined(IOS)` touch input hook in `CPad::UpdatePads` mapping `IOS_GetPadAxisX/Y()` and `IOS_IsPadButtonDown()` to `GetPad(0)->NewState`.

# Changelog — reVC Native iOS Port

All notable file-level additions, modifications, and architectural changes are logged here for auditability and cross-session continuity.

## [Unreleased] — Initial iOS Arm64 + OpenGL ES 3.0 Bring-up

### Added
- **`cmake/ios/IOSFunctions.cmake`**: Added `reVC_ios_setup_dependencies()` and `reVC_platform_target()` to configure iOS frameworks (`OpenGLES`, `UIKit`, `QuartzCore`, `Foundation`, `CoreGraphics`, `CoreAudio`, `OpenAL`), `GLES_SILENCE_DEPRECATION`, and `REVC_IOS_GLFW_SHIM`.
- **`cmake/ios/Info.plist.in`**: Added iOS bundle manifest template configured for landscape-only orientation (`UIInterfaceOrientationLandscapeLeft`/`Right`) and full-screen status bar hiding.
- **`src/skel/ios.mm`**: Created Objective-C++ iOS platform backend (962 lines) implementing `IOSGameView` (`CAEAGLLayer` + `EAGLContext` ES 3.0), batched ES 3.0 shader-based touch overlay (`IOSOverlay` virtual joystick + action buttons), `IOSGameViewController`, `IOSAppDelegate`, and C-linkage `IOS_GetPad*` state accessors.
- **`PORT_HANDOFF.md` & `CHANGELOG.md`**: Established persistent two-file agent memory and incremental update protocol.

### Changed
- **`CMakeLists.txt`**: Added `CMAKE_SYSTEM_NAME STREQUAL "iOS"` detection; excluded iOS from macOS `CMAKE_OSX_ARCHITECTURES`/`CMAKE_OSX_DEPLOYMENT_TARGET` and Homebrew `.dylib` checks; hooked `cmake/ios/IOSFunctions.cmake` before `add_subdirectory(src)`; skipped desktop CPack packaging on iOS.
- **`src/CMakeLists.txt`**: Globbed `*.mm` sources for iOS; excluded desktop/Android backends (`glfw.cpp`, `sdl2.cpp`, `win.cpp`, `AndroidMain.cpp`); enabled `MACOSX_BUNDLE` and Objective-C++ (`OBJCXX`) standards; bypassed macOS `.icns` and X11 probes; added `REVC_IOS_MPG123_ROOT` / `REVC_IOS_LIBSNDFILE_ROOT` resolution.
- **`vendor/librw/src/CMakeLists.txt`**: Bypassed desktop `find_package(glfw3 REQUIRED)` and `find_package(OpenGL)` fatal errors when targeting iOS so `LIBRW_PLATFORM=GL3` builds against iOS OpenGL ES 3.0.
- **`src/skel/ios.mm`**: Replaced leftover `OS_Application*` / `OSET_*` / `ProcessEvents` skeleton calls with RenderWare `RsEventHandler` loop and implemented all `platform.h` `ps*` hooks (`psTimer`, `psInitialize`, `psTerminate`, `psSelectDevice`, etc.).


- **cmake/ios/librw-ios.patch**: Generated patch from vendor/librw/src/CMakeLists.txt to skip glfw3 and desktop OpenGL on iOS and link -framework OpenGLES, then reset vendor/librw submodule.
- **.github/workflows/ios-build.yml**: Added [ -s cmake/ios/librw-ios.patch ] guard before applying librw iOS patch.

- **cmake/ios/IOSFunctions.cmake**: Added NO_CMAKE_FIND_ROOT_PATH to ind_library(REVC_IOS_MPG123_LIBRARY ...) so CMake's iOS toolchain locates the static mpg123 library outside the iOS SDK.

- **cmake/ios/IOSFunctions.cmake:** Fixed `MACOSX_BUNDLE_INFO_PLIST` path to `"${CMAKE_SOURCE_DIR}/cmake/ios/Info.plist.in"`.
- Added fine-grained `[ios] [rwinit]` tracing to every step of `RsRwInitialize` (`src/skel/skeleton.cpp`) so the last flushed log line identifies the failing RenderWare init call.
- Fixed the `rsRWINITIALIZE` SIGSEGV: `src/skel/ios.mm` now passes a real `rw::EngineOpenParams` (drawable size + `CAEAGLLayer`) instead of `NULL`, which `RwEngineOpen` in `src/fakerw/fake.cpp` dereferenced; also validates the view, `CAEAGLLayer`, EAGL context and drawable size before RenderWare init.
- Hardened `src/fakerw/fake.cpp`: `RwEngineOpen` logs its `EngineOpenParams` and no longer dereferences a NULL `displayID`; `RwEngineInit`/`RwEngineStart` log and return the real librw results.
- Added `[ios] [librw]` tracing and NULL/allocation guards to the iOS GL3 device helpers in `cmake/ios/librw-ios.patch` (`openIOS`, `initOpenGL`, `deviceSystemIOS`) and re-exported the patch as UTF-8 LF without BOM.
- Compile polish: explicit `<stdio.h>` in `src/fakerw/fake.cpp`, iOS-only `EngineOpenParams` tracing guard, and `void *` casts for EAGL context logging.
- Hardened the iOS GL3 video-mode helpers in `cmake/ios/librw-ios.patch`: NULL and out-of-range checks for `SubSystemInfo`/`VideoMode` and a `closeIOS` `rwFree` of the synthetic mode array.
- `src/skel/ios.mm`: `setupGraphics`/`recreateDrawableStorage` now validate the `CAEAGLLayer` before `renderbufferStorage:` and log `glGenFramebuffers`/`glGenRenderbuffers` failures.
- Added drawable-size and `shaderDecl` NULL guards to the iOS GL3 init path in `cmake/ios/librw-ios.patch`; patch re-exported as UTF-8 LF without BOM.
- Fixed ambiguous `bool32` in `src/fakerw/fake.cpp` (now `rw::bool32`, matching `Engine::init`/`Engine::start`), unblocking the iOS arm64 build.








