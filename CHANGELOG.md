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
