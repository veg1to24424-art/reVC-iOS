# ============================================================================
#  iOS platform support for reVC (arm64, OpenGL ES 3.0)
# ============================================================================
#
#  Mirrors cmake/nx/NXFunctions.cmake: the top level CMakeLists.txt only has to
#  append this directory to CMAKE_MODULE_PATH and include() this file, and the
#  reVC_platform_target() hook defined here is picked up at the end of
#  src/CMakeLists.txt.
#
#  Configure with:
#
#    cmake -G Xcode -B build-ios \
#          -DCMAKE_SYSTEM_NAME=iOS \
#          -DCMAKE_OSX_SYSROOT=iphoneos \
#          -DCMAKE_OSX_ARCHITECTURES=arm64 \
#          -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0
#
#  Optional cache variables:
#
#    -DREVC_IOS_MPG123_ROOT=/path/to/mpg123-ios  static arm64 mpg123 (lib/ + include/)
#    -DREVC_IOS_BUNDLE_ID=com.yourteam.revc
#    -DREVC_IOS_CODE_SIGN_IDENTITY="Apple Development"
#    -DREVC_IOS_VIRTUAL_CONTROLS=OFF             hide the on-screen controls
#
# ============================================================================

if(NOT CMAKE_SYSTEM_NAME STREQUAL "iOS")
    message(FATAL_ERROR "IOSFunctions.cmake was included for a non-iOS target")
endif()

set(REVC_IOS_DEPLOYMENT_TARGET "12.0" CACHE STRING "Minimum iOS version")
set(REVC_IOS_BUNDLE_ID "io.github.mrxenginner.reVC" CACHE STRING "iOS bundle identifier")
set(REVC_IOS_DEVICE_FAMILY "1,2" CACHE STRING "Targeted device family, 1=iPhone 2=iPad")
set(REVC_IOS_CODE_SIGN_STYLE "Automatic" CACHE STRING "Xcode code signing style")
set(REVC_IOS_CODE_SIGN_IDENTITY "Apple Development" CACHE STRING "Xcode code signing identity")
set(REVC_IOS_MPG123_ROOT "" CACHE PATH
    "Root of a static arm64 mpg123 build (expects lib/ and include/)")
set(REVC_IOS_LIBSNDFILE_ROOT "" CACHE PATH
    "Root of a static arm64 libsndfile build, used when REVC_WITH_LIBSNDFILE=ON")

option(REVC_IOS_VIRTUAL_CONTROLS "Draw the on-screen joystick and action buttons" ON)
option(REVC_IOS_GLFW_SHIM
    "Export glfwGetProcAddress()/glfwSwapInterval()/glfwGetTime() from the OpenGLES framework, which is what librw's GL3 backend uses as its GL loader" ON)

# Frameworks the platform layer needs. OpenGLES is the renderer; UIKit and
# QuartzCore host the CAEAGLLayer; the rest back audio, input and the app
# bundle itself.
set(REVC_IOS_FRAMEWORKS
        OpenGLES
        UIKit
        QuartzCore
        Foundation
        CoreGraphics
        CoreAudio
        AudioToolbox
        AVFoundation
        CoreFoundation
        GameController
)

# ----------------------------------------------------------------------------
#  Imported targets for the dependencies that come from Homebrew on macOS.
#  Called from the top level before add_subdirectory(src) so that
#  src/CMakeLists.txt can keep linking OpenAL::OpenAL / MPG123::libmpg123
#  without any iOS special casing.
# ----------------------------------------------------------------------------
function(reVC_ios_setup_dependencies)
    # --- OpenAL -------------------------------------------------------------
    # iOS still ships OpenAL.framework (deprecated, but functional).
    if(NOT TARGET OpenAL::OpenAL)
        find_library(REVC_IOS_OPENAL_LIBRARY OpenAL REQUIRED)
        message(STATUS "iOS OpenAL: ${REVC_IOS_OPENAL_LIBRARY}")
        add_library(OpenAL::OpenAL INTERFACE IMPORTED GLOBAL)
        set_target_properties(OpenAL::OpenAL PROPERTIES
            INTERFACE_LINK_LIBRARIES "${REVC_IOS_OPENAL_LIBRARY}")
    endif()

    # --- mpg123 -------------------------------------------------------------
    # reVC always links mpg123: it backs the MP3 decoder used when
    # REVC_WITH_LIBSNDFILE is OFF (the default). There is no system package on
    # iOS, so it has to be supplied as a static arm64 build.
    if(NOT TARGET MPG123::libmpg123)
        if(REVC_IOS_MPG123_ROOT AND EXISTS "${REVC_IOS_MPG123_ROOT}/lib")
            find_library(REVC_IOS_MPG123_LIBRARY
                NAMES libmpg123.a mpg123
                PATHS "${REVC_IOS_MPG123_ROOT}/lib"
                NO_CMAKE_FIND_ROOT_PATH
                NO_DEFAULT_PATH REQUIRED)
            message(STATUS "iOS mpg123: ${REVC_IOS_MPG123_LIBRARY}")
            add_library(MPG123::libmpg123 STATIC IMPORTED GLOBAL)
            set_target_properties(MPG123::libmpg123 PROPERTIES
                IMPORTED_LOCATION "${REVC_IOS_MPG123_LIBRARY}"
                INTERFACE_INCLUDE_DIRECTORIES "${REVC_IOS_MPG123_ROOT}/include")
        else()
            message(FATAL_ERROR
                "iOS needs a static arm64 mpg123 because "
                "${PROJECT}_WITH_LIBSNDFILE is OFF (the default).\n"
                "Build it with:\n"
                "  ./configure --host=arm64-apple-darwin "
                "CC=\"xcrun -sdk iphoneos clang -arch arm64\" "
                "--disable-shared --enable-static --with-cpu=generic\n"
                "then configure reVC with "
                "-D${PROJECT}_IOS_MPG123_ROOT=/path/to/mpg123-ios\n"
                "Alternatively pass -D${PROJECT}_WITH_LIBSNDFILE=ON and provide "
                "-D${PROJECT}_IOS_LIBSNDFILE_ROOT.")
        endif()
    endif()
endfunction()

# ----------------------------------------------------------------------------
#  Bundle / target configuration. Invoked from src/CMakeLists.txt as
#  reVC_platform_target(${EXECUTABLE} INSTALL), the same contract the Switch
#  port implements.
# ----------------------------------------------------------------------------
function(reVC_platform_target target)
    if(NOT TARGET ${target})
        return()
    endif()

    set_target_properties(${target} PROPERTIES
        MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_INFO_PLIST "${CMAKE_SOURCE_DIR}/cmake/ios/Info.plist.in"
        MACOSX_BUNDLE_BUNDLE_NAME "Vice City"
        MACOSX_BUNDLE_GUI_IDENTIFIER "${REVC_IOS_BUNDLE_ID}"
        MACOSX_BUNDLE_BUNDLE_VERSION "1.0"
        MACOSX_BUNDLE_SHORT_VERSION_STRING "1.0"
        MACOSX_BUNDLE_COPYRIGHT "reVC contributors"
        XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "${REVC_IOS_BUNDLE_ID}"
        XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "${REVC_IOS_DEVICE_FAMILY}"
        XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET "${REVC_IOS_DEPLOYMENT_TARGET}"
        XCODE_ATTRIBUTE_CODE_SIGN_STYLE "${REVC_IOS_CODE_SIGN_STYLE}"
        XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY "${REVC_IOS_CODE_SIGN_IDENTITY}"
        XCODE_ATTRIBUTE_CLANG_ENABLE_OBJC_ARC YES
        XCODE_ATTRIBUTE_ENABLE_BITCODE NO
        XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS "iphoneos"
        XCODE_ATTRIBUTE_SKIP_INSTALL NO
        # The bundle is self contained; nothing is loaded from Frameworks.
        BUILD_WITH_INSTALL_RPATH FALSE
        OBJCXX_STANDARD 11
        OBJCXX_STANDARD_REQUIRED ON
        OBJCXX_EXTENSIONS OFF
    )

    target_compile_definitions(${target} PRIVATE
        IOS
        POSIX
        RW_GL3
        GLES_SILENCE_DEPRECATION
        HAVE_EFFICIENT_UNALIGNED_ACCESS
        VECTORIZE_SINCOS
    )
    if(REVC_IOS_VIRTUAL_CONTROLS)
        target_compile_definitions(${target} PRIVATE IOS_VIRTUAL_CONTROLS)
    endif()
    if(REVC_IOS_GLFW_SHIM)
        # src/skel/ios.mm exports the few GLFW symbols librw's GL3 backend needs
        # to resolve GL entry points (see vendor/librw/src/CMakeLists.txt, which
        # skips find_package(glfw3) for iOS).
        target_compile_definitions(${target} PRIVATE REVC_IOS_GLFW_SHIM)
    endif()

    # src/skel/ios.mm is Objective-C++ and uses ARC.
    target_compile_options(${target} PRIVATE
        "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>"
        "$<$<COMPILE_LANGUAGE:OBJC>:-fobjc-arc>"
    )

    foreach(framework IN LISTS REVC_IOS_FRAMEWORKS)
        target_link_libraries(${target} PRIVATE "-framework ${framework}")
    endforeach()

    # Game data has to live inside the bundle for iOS.
    set(resources_dir "$<TARGET_BUNDLE_CONTENT_DIR:${target}>/Resources")
    if(EXISTS "${PROJECT_SOURCE_DIR}/LICENSE.md")
        add_custom_command(TARGET ${target} POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E make_directory "${resources_dir}"
            COMMAND ${CMAKE_COMMAND} -E copy_if_different
                "${PROJECT_SOURCE_DIR}/LICENSE.md" "${resources_dir}/LICENSE"
            COMMENT "Copying LICENSE into the iOS app bundle")
    endif()
    if(EXISTS "${PROJECT_SOURCE_DIR}/gamefiles")
        add_custom_command(TARGET ${target} POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E remove_directory "${resources_dir}/gamefiles"
            COMMAND ${CMAKE_COMMAND} -E copy_directory
                "${PROJECT_SOURCE_DIR}/gamefiles" "${resources_dir}/gamefiles"
            COMMENT "Copying gamefiles into the iOS app bundle")
    endif()

    # Home Screen icon: loose PNGs in the bundle root, referenced by
    # CFBundleIconFiles/CFBundleIcons in Info.plist.in. The bundle has no asset
    # catalog, so the script copies (or sips-generates) the standard sizes next
    # to the executable. It is idempotent, so the CI packaging step runs it
    # again after stripping Resources.
    set(app_icon_script "${CMAKE_CURRENT_LIST_DIR}/generate-app-icons.sh")
    if(APPLE AND EXISTS "${app_icon_script}")
        add_custom_command(TARGET ${target} POST_BUILD
            COMMAND /bin/sh "${app_icon_script}"
                "$<TARGET_BUNDLE_CONTENT_DIR:${target}>"
            COMMENT "Installing the iOS Home Screen app icon")
    endif()

    if(${PROJECT}_INSTALL)
        install(TARGETS ${target} BUNDLE DESTINATION ".")
    endif()
endfunction()
