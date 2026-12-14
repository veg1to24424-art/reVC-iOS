// ============================================================================
//  src/skel/ios.mm  --  iOS (arm64) platform layer for reVC, OpenGL ES 3.0
// ============================================================================
//
//  Sibling of src/skel/glfw/glfw.cpp, src/skel/sdl2/sdl2.cpp and
//  src/skel/win/win.cpp. CMake selects this file when CMAKE_SYSTEM_NAME is
//  "iOS" (see cmake/ios/IOSFunctions.cmake and src/CMakeLists.txt).
//
//  It supplies:
//    * a UIApplicationMain() entry point and app delegate,
//    * a UIView whose backing layer is a CAEAGLLayer, driven by an
//      EAGLContext created with kEAGLRenderingAPIOpenGLES3,
//    * a dedicated game thread that owns the EAGL context and runs the
//      skeleton's OS_Application* loop,
//    * the faked screen framebuffer that librw's GL3 backend renders into,
//    * an on-screen joystick plus action buttons, drawn with ES 3.0.
//
//  Configure with:
//    cmake -G Xcode -B build-ios -DCMAKE_SYSTEM_NAME=iOS \
//          -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
//          -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0
//
//  If src/skel/skeleton.cpp already owns main() and the OS_Application* layer
//  (as it does for the desktop builds), configure with
//  -DIOS_EXTERNAL_SKELETON=ON; this file then only provides the
//  window/GL/input layer and the game is started by the skeleton itself.
// ============================================================================

#if defined(IOS)

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <cstddef>
#include <cstdarg>
#include <cstdint>
#include <cerrno>
#include <ctime>
#include <string>
#include <vector>

#include <sys/time.h>
#include <sys/types.h>
#include <pthread.h>
#include <signal.h>
#include <dlfcn.h>
#include <unistd.h>
#include <stdint.h>
// ucontext_t / uc_mcontext: gives the interrupted PC/LR/SP/FP when backtrace()
// cannot unwind (it commonly returns 0 frames through an arm64 signal frame).
//
// Apple's public <ucontext.h> is wrapped in
//   #error The deprecated ucontext routines require _XOPEN_SOURCE to be defined
// (iPhoneOS 26.5 SDK, ucontext.h:51), and it only exposes ucontext_t when
// _XOPEN_SOURCE is set. <sys/ucontext.h> is the very header <ucontext.h>
// includes in that case -- same ucontext_t, same arm64 __darwin_mcontext64 --
// but without the deprecated getcontext()/swapcontext() prototypes and without
// the feature-test-macro requirement, so prefer it. <ucontext.h> is still used
// as a fallback with _XOPEN_SOURCE defined just for that one include (and
// removed again immediately, so no other header in this TU sees it), and the
// private type headers are the last resort. Without any of the three the crash
// handler simply skips the register dump.
#if defined(__has_include)
#  if __has_include(<sys/ucontext.h>)
#    include <sys/ucontext.h>          /* ucontext_t + arm64 mcontext */
#    define IOS_HAVE_UCONTEXT 1
#  elif __has_include(<ucontext.h>)
#    if !defined(_XOPEN_SOURCE)
#      define IOS_UCONTEXT_DEFINED_XOPEN 1
#      define _XOPEN_SOURCE 600
#    elif _XOPEN_SOURCE < 500
#      undef _XOPEN_SOURCE
#      define _XOPEN_SOURCE 600
#    endif
#    include <ucontext.h>              /* pulls in <sys/ucontext.h> */
#    if defined(IOS_UCONTEXT_DEFINED_XOPEN)
#      undef _XOPEN_SOURCE
#      undef IOS_UCONTEXT_DEFINED_XOPEN
#    endif
#    define IOS_HAVE_UCONTEXT 1
#  elif __has_include(<sys/_types/_ucontext.h>)
#    include <sys/_types/_ucontext.h>  /* private: ucontext_t typedef */
#    include <machine/_mcontext.h>     /* private: __darwin_mcontext64 */
#    define IOS_HAVE_UCONTEXT 1
#  endif
#else
#  include <ucontext.h>
#  define IOS_HAVE_UCONTEXT 1
#endif

// backtrace() / backtrace_symbols_fd() come from <execinfo.h>, which the iOS SDK
// ships. The __has_include guard only keeps the file buildable on a toolchain
// without it; the crash handler then says so instead of dumping frames.
#if defined(__has_include)
#  if __has_include(<execinfo.h>)
#    include <execinfo.h>
#    define IOS_HAVE_EXECINFO 1
#  endif
#endif

#include "crossplatform.h"
#include "platform.h"

// Implemented in src/core/main.cpp: loads TheText/fonts/audio
// (CGame::InitialiseOnceAfterRW) and boots the world/player (InitialiseGame /
// CGame::Initialise) exactly like the desktop GS_INIT_PLAYING_GAME path.
extern "C" int IOS_InitialiseGame(void);

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#include <OpenGLES/ES3/gl.h>
#include <OpenGLES/ES3/glext.h>

// ---------------------------------------------------------------------------
//  Pad state handed to the game
// ---------------------------------------------------------------------------

// Button identifiers. The indices are the order CPad::UpdatePads() reads them
// (see the `#if defined(IOS)` block in src/core/Pad.cpp: 0 Cross, 1 Circle,
// 2 Square, 3 Triangle, 4 Start, 5 LeftShoulder1, 6 RightShoulder1) and the
// names are the PlayStation buttons those CControllerState fields stand for,
// so the comments describe Vice City's default mapping.
enum IOSPadButton {
    IOS_PADBTN_CROSS = 0,   // sprint on foot, accelerate in a vehicle
    IOS_PADBTN_CIRCLE,      // fire
    IOS_PADBTN_SQUARE,      // jump on foot, brake in a vehicle
    IOS_PADBTN_TRIANGLE,    // enter or leave a vehicle
    IOS_PADBTN_START,       // pause menu
    IOS_PADBTN_L1,          // change radio station, answer phone, look behind
    IOS_PADBTN_R1,          // handbrake in a vehicle, lock target on foot
    IOS_PADBTN_COUNT
};

struct IOSPadState {
    float axisX;               // -1 (left) .. 1 (right)
    float axisY;               // -1 (down) .. 1 (up)
    bool  buttons[IOS_PADBTN_COUNT];
    bool  connected;           // always true, kept for symmetry with gamepads
};

static IOSPadState gPadState;
static pthread_mutex_t gPadMutex = PTHREAD_MUTEX_INITIALIZER;

// Set from the main thread when UIKit invalidated the CAEAGLLayer drawable
// (returning from the background, an orientation change, a bounds change); the
// game thread consumes it and rebuilds the colour renderbuffer's storage. The
// EAGL context is owned by the game thread, so the reallocation has to happen
// there rather than in layoutSubviews.
static volatile bool gIOSDrawableNeedsStorage = false;

// Whether data/gta_vc.dat was found by IOS_LogStartupReport(). The game thread
// only boots the world (IOS_InitialiseGame) when the assets are actually there;
// otherwise CGame::Process would run against an uninitialised world.
static bool gIOSAssetsPresent = false;

// Wall clock helper used by the frame loop and by OS_TimeAccurate().
static double IOS_WallTime(void)
{
    struct timeval tv;
    gettimeofday(&tv, __null);
    return (double)tv.tv_sec + (double)tv.tv_usec / 1000000.0;
}

extern "C" {

const IOSPadState *IOS_GetPadState(void)
{
    return &gPadState;
}

float IOS_GetPadAxisX(void)
{
    return gPadState.axisX;
}

float IOS_GetPadAxisY(void)
{
    return gPadState.axisY;
}

int IOS_IsPadButtonDown(int button)
{
    if (button < 0 || button >= IOS_PADBTN_COUNT)
        return 0;
    return gPadState.buttons[button] ? 1 : 0;
}

}

// CapturePad() is declared in src/skel/crossplatform.h and called from
// CPad::UpdatePads() on the desktop backends. iOS feeds the pad state directly
// from the touch overlay, so the symbol only has to exist (C++ linkage, exactly
// matching the crossplatform.h declaration).
void CapturePad(RwInt32 padID)
{
    (void)padID;
}

// ---------------------------------------------------------------------------
//  Documents folder + memory budget
// ---------------------------------------------------------------------------
//
// _psGetUserFilesFolder() is declared locally by its consumers
// (src/core/FileMgr.cpp, src/save/PCSave.cpp, src/save/MemoryCard.cpp) as
// `const char *_psGetUserFilesFolder();`, i.e. C++ linkage, so this definition
// must stay outside the extern "C" block above.
const char *_psGetUserFilesFolder()
{
    static std::string folder;
    if (folder.empty()){
        @autoreleasepool {
            NSArray<NSString *> *paths =
                NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                    NSUserDomainMask, YES);
            NSString *documents = paths.count > 0 ? [paths objectAtIndex:0] : nil;
            if (documents == __null)
                documents = [NSHomeDirectory()
                    stringByAppendingPathComponent:@"Documents"];
            const char *fileSystemPath = [documents fileSystemRepresentation];
            if (fileSystemPath != __null)
                folder = fileSystemPath;
        }
    }
    return folder.empty() ? "" : folder.c_str();
}

// Declared in src/core/Streaming.cpp as `extern size_t _dwMemAvailPhys;`.
// 512 MiB leaves CStreaming a ~251 MiB budget, comfortable for VC's asset set
// on every device the app supports.
size_t _dwMemAvailPhys = (size_t)512 * 1024 * 1024;

// Declared in src/skel/crossplatform.h (line 70, non-Windows branch) as
// `extern long _dwOperatingSystemVersion;` and consumed by
// CControllerConfigManager::InitDefaultControlConfiguration().
long _dwOperatingSystemVersion = 0;

// Declared in src/skel/crossplatform.h (line 122) as `extern RwUInt32 gGameState;`.
RwUInt32 gGameState = 0;

// Declared in src/skel/crossplatform.h (line 106, under DETECT_JOYSTICK_MENU);
// written by the joystick-detection menu and read by
// SaveINIControllerSettings() in src/core/re3.cpp. Defined unconditionally
// because ios.mm does not include src/core/config.h, which is what normally
// turns DETECT_JOYSTICK_MENU on; the type matches glfw.cpp/sdl2.cpp/win.cpp.
char gSelectedJoystickName[128] = "";

// ---------------------------------------------------------------------------
//  Early diagnostics: log file redirection, startup report, crash backtraces
// ---------------------------------------------------------------------------
//
// On a device there is no console, so main() points stderr at
// <Documents>/reVC_ios_log.txt (Documents is browsable through the Files app
// thanks to UIFileSharingEnabled) and every diagnostic ends up there. Line
// buffering keeps the tail of the log intact when the process dies in a signal
// handler: each finished line has already been flushed.

#define IOS_LOG_FILENAME "reVC_ios_log.txt"

// Where stderr is redirected to; empty until IOS_OpenLogFile() has run.
static char gIOSLogPath[1024] = "";
// The redirected stream, so the signal handler can find its descriptor without
// touching stdio.
static FILE *volatile gIOSLogFile = __null;
// Descriptor behind gIOSLogFile; the signal handler writes to it directly.
static volatile int gIOSLogFd = -1;

static size_t IOS_StrLen(const char *text)
{
    size_t n = 0;
    if (text != __null) {
        while (text[n] != '\0')
            n++;
    }
    return n;
}

// Async-signal-safe: no stdio, no malloc, no locking.
static void IOS_LogRawSize(const char *text, size_t length)
{
    if (text == __null || length == 0)
        return;
    const int fd = (gIOSLogFd >= 0) ? gIOSLogFd : STDERR_FILENO;
    size_t written = 0;
    while (written < length) {
        const ssize_t wrote = write(fd, text + written, length - written);
        if (wrote <= 0)
            break;
        written += (size_t)wrote;
    }
}

static void IOS_LogRaw(const char *text)
{
    IOS_LogRawSize(text, IOS_StrLen(text));
}

// printf-style logging aimed at the log file (through stderr, which main()
// redirects). Flushed immediately so a crash cannot swallow the last line.
static void IOS_Logf(const char *format, ...)
{
    va_list args;
    va_start(args, format);
    vfprintf(stderr, format, args);
    va_end(args);
    fflush(stderr);
}

static void IOS_Log(const char *text)
{
    if (text == __null)
        return;
    fputs(text, stderr);
    fputc('\n', stderr);
    fflush(stderr);
}

// Async-signal-safe integer formatting: the crash handler cannot use stdio
// (the process is already corrupt) and snprintf may take locks.
static void IOS_LogHexU(uintptr_t value)
{
    static const char digits[] = "0123456789abcdef";
    char out[2 + sizeof(uintptr_t) * 2];
    int len = 0;
    bool started = false;
    out[len++] = '0';
    out[len++] = 'x';
    for (int shift = (int)(sizeof(uintptr_t) * 8) - 4; shift >= 0; shift -= 4) {
        const unsigned nibble = (unsigned)((value >> shift) & 0xF);
        if (nibble != 0)
            started = true;
        if (started || shift == 0)
            out[len++] = digits[nibble];
    }
    IOS_LogRawSize(out, (size_t)len);
}

static void IOS_LogInt(int value)
{
    char out[16];
    char digits[16];
    int len = 0;
    int count = 0;
    unsigned magnitude;
    if (value < 0) {
        out[len++] = '-';
        magnitude = (unsigned)(-(value + 1)) + 1u;
    } else {
        magnitude = (unsigned)value;
    }
    do {
        digits[count++] = (char)('0' + (magnitude % 10u));
        magnitude /= 10u;
    } while (magnitude != 0);
    while (count > 0)
        out[len++] = digits[--count];
    IOS_LogRawSize(out, (size_t)len);
}

static const char *IOS_SignalName(int sig)
{
    switch (sig) {
    case SIGSEGV: return "SIGSEGV";
    case SIGBUS:  return "SIGBUS";
    case SIGABRT: return "SIGABRT";
    case SIGILL:  return "SIGILL";
    case SIGFPE:  return "SIGFPE";
    default:      return "UNKNOWN";
    }
}

// Human-readable si_code for the faults that matter on arm64/iOS. The library
// constants are only referenced when the SDK exposes them.
static const char *IOS_SignalCodeName(int sig, int code)
{
    switch (sig) {
    case SIGBUS:
        switch (code) {
#ifdef BUS_ADRALN
        case BUS_ADRALN: return "BUS_ADRALN (unaligned address access)";
#endif
#ifdef BUS_ADRERR
        case BUS_ADRERR: return "BUS_ADRERR (nonexistent physical address)";
#endif
#ifdef BUS_OBJERR
        case BUS_OBJERR: return "BUS_OBJERR (object-specific hardware error)";
#endif
        default: return "";
        }
    case SIGSEGV:
        switch (code) {
#ifdef SEGV_MAPERR
        case SEGV_MAPERR: return "SEGV_MAPERR (address not mapped)";
#endif
#ifdef SEGV_ACCERR
        case SEGV_ACCERR: return "SEGV_ACCERR (invalid permissions)";
#endif
        default: return "";
        }
    default:
        return "";
    }
}

// Alternate signal stack: a stack-overflow SIGSEGV/SIGBUS leaves the normal
// stack unusable, so the handler (and backtrace) run somewhere else.
static char gIOSSignalStack[64 * 1024] __attribute__((aligned(16)));
// Set while the handler runs; a fault inside the handler then exits instead of
// recursing forever.
static volatile sig_atomic_t gIOSCrashHandlerActive = 0;

// Writes the signal, fault code/address and the interrupted arm64 registers,
// then a backtrace, using only async-signal-safe calls (write, backtrace,
// backtrace_symbols_fd). backtrace() frequently returns 0 frames on iOS/arm64
// (no frame pointers, unwinding through a signal frame), so the PC/LR/SP/FP
// from ucontext are written first and are the reliable part of the dump.
static void IOS_CrashHandler(int sig, siginfo_t *info, void *ucontext)
{
    if (gIOSCrashHandlerActive) {
        // A second fault while logging: leave immediately rather than risk a
        // re-entrant crash on a half-written log.
        _exit(128 + sig);
    }
    gIOSCrashHandlerActive = 1;

    IOS_LogRaw("\n[ios] *** fatal signal: ");
    IOS_LogRaw(IOS_SignalName(sig));
    IOS_LogRaw(" ***\n");

    if (info != __null) {
        IOS_LogRaw("[ios] si_code=");
        IOS_LogInt(info->si_code);
        const char *codeName = IOS_SignalCodeName(sig, info->si_code);
        if (codeName[0] != '\0') {
            IOS_LogRaw(" ");
            IOS_LogRaw(codeName);
        }
        IOS_LogRaw("\n[ios] fault address: ");
        IOS_LogHexU((uintptr_t)info->si_addr);
        IOS_LogRaw("\n");
    } else {
        IOS_LogRaw("[ios] no siginfo (handler installed without SA_SIGINFO)\n");
    }

#if defined(IOS_HAVE_UCONTEXT) && defined(__APPLE__) && defined(__arm64__)
    {
        // uc_mcontext is a `mcontext_t` (struct __darwin_mcontext64 *) on arm64;
        // its __ss member is the __darwin_arm_thread_state64 saved at the fault.
        // __DARWIN_UNIX03 selects the POSIX spelling (__ss/__pc) that every
        // current SDK uses; the legacy spelling (ss/pc) keeps a non-UNIX03
        // build compiling.
        const ucontext_t *uc = (const ucontext_t *)ucontext;
        if (uc != __null && uc->uc_mcontext != __null) {
            mcontext_t mc = uc->uc_mcontext;
#if defined(__DARWIN_UNIX03) && __DARWIN_UNIX03
            IOS_LogRaw("[ios] pc=");
            IOS_LogHexU((uintptr_t)mc->__ss.__pc);
            IOS_LogRaw(" lr=");
            IOS_LogHexU((uintptr_t)mc->__ss.__lr);
            IOS_LogRaw(" sp=");
            IOS_LogHexU((uintptr_t)mc->__ss.__sp);
            IOS_LogRaw(" fp=");
            IOS_LogHexU((uintptr_t)mc->__ss.__fp);
#else
            IOS_LogRaw("[ios] pc=");
            IOS_LogHexU((uintptr_t)mc->ss.pc);
            IOS_LogRaw(" lr=");
            IOS_LogHexU((uintptr_t)mc->ss.lr);
            IOS_LogRaw(" sp=");
            IOS_LogHexU((uintptr_t)mc->ss.sp);
            IOS_LogRaw(" fp=");
            IOS_LogHexU((uintptr_t)mc->ss.fp);
#endif
            IOS_LogRaw("\n");
        } else {
            IOS_LogRaw("[ios] no ucontext registers available\n");
        }
    }
#else
    (void)ucontext;
    IOS_LogRaw("[ios] register dump not available on this architecture\n");
#endif

    IOS_LogRaw("[ios] backtrace:\n");

    // 128 frames is more than enough to identify a reVC call site.
#if defined(IOS_HAVE_EXECINFO)
    void *frames[128];
    const int count = backtrace(frames, 128);
    const int fd = (gIOSLogFd >= 0) ? gIOSLogFd : STDERR_FILENO;
    if (count > 0) {
        backtrace_symbols_fd(frames, count, fd);
    } else {
        IOS_LogRaw("[ios] backtrace returned 0 frames - use pc/lr/sp above\n");
    }
#else
    IOS_LogRaw("[ios] backtrace support unavailable in this SDK\n");
#endif

    IOS_LogRaw("[ios] end of backtrace\n");

    _exit(128 + sig);
}

static void IOS_InstallCrashHandlers(void)
{
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_sigaction = IOS_CrashHandler;
    sigemptyset(&action.sa_mask);
    // SA_SIGINFO: the handler receives siginfo_t (fault address/code) and the
    // interrupted ucontext (PC/LR/SP/FP); SA_ONSTACK: run on the alternate
    // signal stack so a stack-overflow fault can still be logged.
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;

    stack_t altStack;
    memset(&altStack, 0, sizeof(altStack));
    altStack.ss_sp = gIOSSignalStack;
    altStack.ss_size = sizeof(gIOSSignalStack);
    altStack.ss_flags = 0;
    if (sigaltstack(&altStack, __null) != 0)
        IOS_Logf("[ios] sigaltstack failed: errno %d\n", errno);

    static const int kSignalList[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL,
                                       SIGFPE };
    const size_t count = sizeof(kSignalList) / sizeof(kSignalList[0]);
    for (size_t i = 0; i < count; i++) {
        if (sigaction(kSignalList[i], &action, __null) != 0)
            IOS_Logf("[ios] sigaction(%d) failed: errno %d\n",
                     kSignalList[i], errno);
    }
}

// Points stderr at <Documents>/reVC_ios_log.txt with line buffering. Must run
// first thing in main(), before anything else can print.
static bool IOS_OpenLogFile(void)
{
    const char *documents = _psGetUserFilesFolder();

    if (documents != __null && documents[0] != '\0') {
        snprintf(gIOSLogPath, sizeof(gIOSLogPath), "%s/%s", documents,
                 IOS_LOG_FILENAME);
    } else {
        // No Documents folder (very unusual): log next to the working directory.
        snprintf(gIOSLogPath, sizeof(gIOSLogPath), "%s", IOS_LOG_FILENAME);
    }

    FILE *fp = freopen(gIOSLogPath, "w", stderr);
    if (fp == __null) {
        // Keep stderr usable for the rest of the run and warn about it.
        fprintf(stderr, "[ios] freopen(\"%s\") failed: errno %d\n",
                gIOSLogPath, errno);
        gIOSLogPath[0] = '\0';
        gIOSLogFile = __null;
        gIOSLogFd = -1;
        return false;
    }

    // Line buffered: a completed line is already on disk, which is what makes
    // the log readable after a crash.
    setvbuf(fp, __null, _IOLBF, 0);
    gIOSLogFile = fp;
    // Cache the descriptor: the crash handler must not go through stdio.
    const int fd = fileno(fp);
    gIOSLogFd = fd >= 0 ? fd : STDERR_FILENO;
    return true;
}

// Lists the Documents folder: the GTA VC data has to be copied in there through
// the Files app, so the names are the fastest way to spot a wrong layout.
static void IOS_LogDocumentsListing(void)
{
    const char *folder = _psGetUserFilesFolder();
    if (folder == __null || folder[0] == '\0') {
        IOS_Log("[ios] Documents: could not be resolved");
        return;
    }

    @autoreleasepool {
        NSString *path = [NSString stringWithUTF8String:folder];
        if (path == nil) {
            IOS_Log("[ios] Documents path is not valid UTF-8");
            return;
        }

        NSFileManager *manager = [NSFileManager defaultManager];
        NSError *error = nil;
        NSArray<NSString *> *entries =
            [manager contentsOfDirectoryAtPath:path error:&error];
        if (entries == nil) {
            const char *reason = (error != nil) ?
                [[error localizedDescription] UTF8String] : "unknown";
            IOS_Logf("[ios] Documents listing failed: %s\n",
                     reason != __null ? reason : "unknown");
            return;
        }

        IOS_Logf("[ios] Documents (%s) holds %lu top-level entries:\n",
                 folder, (unsigned long)entries.count);
        for (NSString *entry in entries)
            IOS_Logf("[ios]   %s\n", [entry UTF8String]);
        if (entries.count == 0)
            IOS_Log("[ios]   (empty - copy the GTA VC files in here)");
    }
}

// Everything logged once, right after the redirect in main().
static void IOS_LogStartupReport(void)
{
    IOS_Log("[ios] ------------------------------------------------");
    IOS_Log("[ios] reVC iOS starting");
    IOS_Logf("[ios] stderr redirected to %s\n", gIOSLogPath[0] != '\0' ?
             gIOSLogPath : "(failed - still on the default stderr)");

    // 1. Working directory: reVC opens its assets through relative paths, so the
    //    process has to sit in Documents.
    const char *documents = _psGetUserFilesFolder();
    if (documents != __null && documents[0] != '\0') {
        const bool chdirOk = (chdir(documents) == 0);
        const int chdirError = errno;
        IOS_Logf("[ios] chdir(\"%s\") %s\n", documents,
                 chdirOk ? "succeeded" : "FAILED");
        if (!chdirOk)
            IOS_Logf("[ios]   errno %d (%s)\n", chdirError,
                     strerror(chdirError));
    } else {
        IOS_Log("[ios] Documents folder could not be resolved - chdir skipped");
    }

    // 2. The asset manifest. Use fcaseopen (the same case-insensitive loader
    //    CFileMgr uses) so this check matches what the game will actually open;
    //    the assets are commonly stored as DATA/GTA_VC.DAT on a case-sensitive
    //    iOS filesystem.
    FILE *assetProbe = fcaseopen("data/gta_vc.dat", "rb");
    if (assetProbe != __null) {
        fclose(assetProbe);
        gIOSAssetsPresent = true;
        IOS_Log("[ios] data/gta_vc.dat exists");
    } else {
        const int accessError = errno;
        gIOSAssetsPresent = false;
        IOS_Logf("[ios] data/gta_vc.dat is MISSING (errno %d: %s)\n",
                 accessError, strerror(accessError));
    }

    // 3. What is actually in Documents.
    IOS_LogDocumentsListing();

    if (gIOSLogFile == __null)
        IOS_Log("[ios] WARNING: no log file - diagnostics only reach Xcode");
    IOS_Log("[ios] ------------------------------------------------");
}

// ---------------------------------------------------------------------------
//  Screen-space drawing for the touch overlay (OpenGL ES 3.0)
// ---------------------------------------------------------------------------

static const char *kUIVertexShader =
    "#version 300 es\n"
    "layout(location = 0) in vec2 aPos;\n"
    "layout(location = 1) in vec4 aColor;\n"
    "out vec4 vColor;\n"
    "void main() {\n"
    "    gl_Position = vec4(aPos, 0.0, 1.0);\n"
    "    vColor = aColor;\n"
    "}\n";

static const char *kUIFragmentShader =
    "#version 300 es\n"
    "precision mediump float;\n"
    "in vec4 vColor;\n"
    "out vec4 oColor;\n"
    "void main() {\n"
    "    oColor = vColor;\n"
    "}\n";

struct UIVertex {
    GLfloat x, y;
    GLfloat r, g, b, a;
};

// Batched renderer for the overlay. Geometry is expressed in pixels with the
// origin at the top left, exactly like -[UITouch locationInView:], and is
// converted to clip space in pushTriangle.
@interface IOSOverlay : NSObject
{
    GLuint  _program;
    GLuint  _vao;
    GLuint  _vbo;
    GLsizei _vboCapacity;
    CGFloat _width;
    CGFloat _height;
    std::vector<UIVertex> _verts;
}
- (BOOL)setup;
- (void)teardown;
- (void)beginFrameWithWidth:(CGFloat)width height:(CGFloat)height;
- (void)rectX:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h
            r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a;
- (void)discX:(CGFloat)x y:(CGFloat)y radius:(CGFloat)radius
            r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a;
- (void)present;
@end

static GLuint IOS_CompileShader(GLenum type, const char *source)
{
    GLuint shader = glCreateShader(type);
    if (shader == 0)
        return 0;
    glShaderSource(shader, 1, &source, __null);
    glCompileShader(shader);

    GLint status = GL_FALSE;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &status);
    if (status != GL_TRUE) {
        GLint logLength = 0;
        glGetShaderiv(shader, GL_INFO_LOG_LENGTH, &logLength);
        if (logLength > 0) {
            std::vector<char> log((size_t)logLength + 1, 0);
            glGetShaderInfoLog(shader, logLength, __null, &log[0]);
            fprintf(stderr, "[ios] shader compile failed: %s\n", &log[0]);
        }
        glDeleteShader(shader);
        return 0;
    }
    return shader;
}

static const CGFloat kTwoPi = 6.28318530717958647692;

// Forward declaration so the batching helpers below can be defined in any order.
@interface IOSOverlay ()
- (void)pushTriangleA:(CGPoint)a b:(CGPoint)b c:(CGPoint)c
                    r:(CGFloat)r g:(CGFloat)g bl:(CGFloat)bl al:(CGFloat)al;
@end

@implementation IOSOverlay

- (BOOL)setup
{
    GLuint vs = IOS_CompileShader(GL_VERTEX_SHADER, kUIVertexShader);
    GLuint fs = IOS_CompileShader(GL_FRAGMENT_SHADER, kUIFragmentShader);
    if (vs == 0 || fs == 0) {
        if (vs) glDeleteShader(vs);
        if (fs) glDeleteShader(fs);
        return NO;
    }

    _program = glCreateProgram();
    glAttachShader(_program, vs);
    glAttachShader(_program, fs);
    glBindAttribLocation(_program, 0, "aPos");
    glBindAttribLocation(_program, 1, "aColor");
    glLinkProgram(_program);
    glDeleteShader(vs);
    glDeleteShader(fs);

    GLint linked = GL_FALSE;
    glGetProgramiv(_program, GL_LINK_STATUS, &linked);
    if (linked != GL_TRUE) {
        fprintf(stderr, "[ios] touch overlay program failed to link\n");
        glDeleteProgram(_program);
        _program = 0;
        return NO;
    }

    glGenVertexArrays(1, &_vao);
    glGenBuffers(1, &_vbo);
    glBindVertexArray(_vao);
    glBindBuffer(GL_ARRAY_BUFFER, _vbo);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(UIVertex),
                          (const void *)offsetof(UIVertex, x));
    glEnableVertexAttribArray(1);
    glVertexAttribPointer(1, 4, GL_FLOAT, GL_FALSE, sizeof(UIVertex),
                          (const void *)offsetof(UIVertex, r));
    glBindVertexArray(0);
    _vboCapacity = 0;
    return YES;
}

- (void)teardown
{
    if (_vbo) glDeleteBuffers(1, &_vbo);
    if (_vao) glDeleteVertexArrays(1, &_vao);
    if (_program) glDeleteProgram(_program);
    _vbo = 0;
    _vao = 0;
    _program = 0;
}

- (void)beginFrameWithWidth:(CGFloat)width height:(CGFloat)height
{
    _width = width > 0.0 ? width : 1.0;
    _height = height > 0.0 ? height : 1.0;
    _verts.clear();
}

- (void)pushTriangleA:(CGPoint)a b:(CGPoint)b c:(CGPoint)c
                    r:(CGFloat)r g:(CGFloat)g bl:(CGFloat)bl al:(CGFloat)al
{
    const CGPoint pts[3] = { a, b, c };
    for (int i = 0; i < 3; i++) {
        UIVertex v;
        v.x = (GLfloat)(pts[i].x / _width * 2.0 - 1.0);
        v.y = (GLfloat)(1.0 - pts[i].y / _height * 2.0);
        v.r = (GLfloat)r;
        v.g = (GLfloat)g;
        v.b = (GLfloat)bl;
        v.a = (GLfloat)al;
        _verts.push_back(v);
    }
}

- (void)rectX:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h
            r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a
{
    CGPoint p0 = CGPointMake(x, y);
    CGPoint p1 = CGPointMake(x + w, y);
    CGPoint p2 = CGPointMake(x + w, y + h);
    CGPoint p3 = CGPointMake(x, y + h);
    [self pushTriangleA:p0 b:p1 c:p2 r:r g:g bl:b al:a];
    [self pushTriangleA:p0 b:p2 c:p3 r:r g:g bl:b al:a];
}

- (void)discX:(CGFloat)x y:(CGFloat)y radius:(CGFloat)radius
            r:(CGFloat)r g:(CGFloat)g b:(CGFloat)b a:(CGFloat)a
{
    const int segments = 32;
    const CGFloat step = kTwoPi / (CGFloat)segments;
    CGPoint centre = CGPointMake(x, y);
    for (int i = 0; i < segments; i++) {
        CGPoint p0 = CGPointMake(x + cosf((float)(i * step)) * radius,
                                 y + sinf((float)(i * step)) * radius);
        CGPoint p1 = CGPointMake(x + cosf((float)((i + 1) * step)) * radius,
                                 y + sinf((float)((i + 1) * step)) * radius);
        [self pushTriangleA:centre b:p0 c:p1 r:r g:g bl:b al:a];
    }
}

- (void)present
{
    if (_program == 0 || _verts.empty())
        return;

    glUseProgram(_program);
    glBindVertexArray(_vao);
    glBindBuffer(GL_ARRAY_BUFFER, _vbo);

    const GLsizeiptr bytes = (GLsizeiptr)(_verts.size() * sizeof(UIVertex));
    if ((GLsizei)_verts.size() > _vboCapacity) {
        glBufferData(GL_ARRAY_BUFFER, bytes, &_verts[0], GL_STREAM_DRAW);
        _vboCapacity = (GLsizei)_verts.size();
    } else {
        glBufferSubData(GL_ARRAY_BUFFER, 0, bytes, &_verts[0]);
    }

    glDisable(GL_DEPTH_TEST);
    glDisable(GL_CULL_FACE);
    glDisable(GL_SCISSOR_TEST);
    glEnable(GL_BLEND);
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    glDrawArrays(GL_TRIANGLES, 0, (GLsizei)_verts.size());

    glBindVertexArray(0);
    glUseProgram(0);
    _verts.clear();
}

@end

// ---------------------------------------------------------------------------
//  On-screen controls
// ---------------------------------------------------------------------------

enum {
    IOS_WIDGET_JOYSTICK = 0,
    IOS_WIDGET_CROSS,
    IOS_WIDGET_CIRCLE,
    IOS_WIDGET_SQUARE,
    IOS_WIDGET_TRIANGLE,
    IOS_WIDGET_START,
    IOS_WIDGET_L1,
    IOS_WIDGET_R1,
    IOS_WIDGET_COUNT
};

struct IOSWidget {
    int     button;   // IOS_PADBTN_* or -1 for the joystick
    CGFloat cx, cy;   // centre, in points
    CGFloat radius;   // radius, in points
    bool    down;
};

// The view whose backing layer is the CAEAGLLayer. It owns the ES 3.0 context,
// the fake screen framebuffer that librw renders into, and the touch overlay.
@interface IOSGameView : UIView
{
@public
    EAGLContext *_context;
    GLuint       _framebuffer;
    GLuint       _colorRenderbuffer;
    GLuint       _depthRenderbuffer;   // depth/stencil for the 3D world
    GLint        _backingWidth;
    GLint        _backingHeight;
    IOSOverlay  *_overlay;
    IOSWidget    _widgets[IOS_WIDGET_COUNT];
    CGFloat      _knobX;   // joystick knob, points
    CGFloat      _knobY;
    NSMutableDictionary *_touchOwners;   // NSValue(UITouch *) -> NSNumber(widget)
}
@property (nonatomic, readonly) EAGLContext *context;

// All four must be called with _context already current on the calling thread.
- (BOOL)setupGraphics;
- (void)teardownGraphics;
- (void)layoutTouchControls;
- (void)drawTouchControls;
- (void)presentRenderbuffer;

// Bind the framebuffer librw should render into and set the viewport.
- (void)bindScreenFramebuffer;

// Re-attach the drawable after CAEAGLLayer discarded its storage (background /
// rotation). Call with _context current, i.e. from the game thread.
- (BOOL)recreateDrawableStorage;
@end

@implementation IOSGameView

+ (Class)layerClass
{
    return [CAEAGLLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        CAEAGLLayer *eaglLayer = (CAEAGLLayer *)self.layer;
        eaglLayer.opaque = YES;
        eaglLayer.drawableProperties = @{
            (NSString *)kEAGLDrawablePropertyRetainedBacking : @NO,
            (NSString *)kEAGLDrawablePropertyColorFormat :
                (NSString *)kEAGLColorFormatRGBA8
        };

        self.multipleTouchEnabled = YES;
        self.exclusiveTouch = NO;
        self.contentMode = UIViewContentModeCenter;
        self.opaque = YES;

        _touchOwners = [NSMutableDictionary dictionary];

        for (int i = 0; i < IOS_WIDGET_COUNT; i++) {
            _widgets[i].button = -1;
            _widgets[i].down = false;
        }
        _widgets[IOS_WIDGET_CROSS].button    = IOS_PADBTN_CROSS;
        _widgets[IOS_WIDGET_CIRCLE].button   = IOS_PADBTN_CIRCLE;
        _widgets[IOS_WIDGET_SQUARE].button   = IOS_PADBTN_SQUARE;
        _widgets[IOS_WIDGET_TRIANGLE].button = IOS_PADBTN_TRIANGLE;
        _widgets[IOS_WIDGET_START].button    = IOS_PADBTN_START;
        _widgets[IOS_WIDGET_L1].button       = IOS_PADBTN_L1;
        _widgets[IOS_WIDGET_R1].button       = IOS_PADBTN_R1;
    }
    return self;
}

- (EAGLContext *)context
{
    return _context;
}

// Creates the ES 3.0 context, the drawable storage and the fake screen
// framebuffer. Must run on the thread that will own the context.
- (BOOL)setupGraphics
{
    CAEAGLLayer *layer = nil;
    if (self.layer != nil && [self.layer isKindOfClass:[CAEAGLLayer class]])
        layer = (CAEAGLLayer *)self.layer;
    if (layer == nil) {
        fprintf(stderr, "[ios] setupGraphics: view layer is not a CAEAGLLayer\n");
        return NO;
    }

    if (_context == nil) {
        _context = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
        if (_context == nil) {
            fprintf(stderr, "[ios] kEAGLRenderingAPIOpenGLES3 unavailable\n");
            return NO;
        }
    }
    if (![EAGLContext setCurrentContext:_context]) {
        fprintf(stderr, "[ios] failed to make the EAGL context current\n");
        return NO;
    }

    glGenFramebuffers(1, &_framebuffer);
    glGenRenderbuffers(1, &_colorRenderbuffer);
    if (_framebuffer == 0 || _colorRenderbuffer == 0) {
        fprintf(stderr,
                "[ios] setupGraphics: glGenFramebuffers/glGenRenderbuffers "
                "failed (framebuffer=%u renderbuffer=%u)\n",
                (unsigned)_framebuffer, (unsigned)_colorRenderbuffer);
        return NO;
    }
    glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
    glBindRenderbuffer(GL_RENDERBUFFER, _colorRenderbuffer);

    if (![_context renderbufferStorage:GL_RENDERBUFFER
                          fromDrawable:layer]) {
        fprintf(stderr, "[ios] renderbufferStorage failed\n");
        return NO;
    }
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                              GL_RENDERBUFFER, _colorRenderbuffer);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH,
                                 &_backingWidth);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT,
                                 &_backingHeight);

    // The EAGL drawable is colour-only, and librw's screen camera (fbo 0) never
    // attaches its own z-buffer to the drawable FBO, so give this FBO a
    // depth/stencil renderbuffer; otherwise every 3D draw would run with the
    // depth test effectively disabled.
    glGenRenderbuffers(1, &_depthRenderbuffer);
    if (_depthRenderbuffer == 0) {
        fprintf(stderr, "[ios] setupGraphics: glGenRenderbuffers(depth) failed\n");
        return NO;
    }
    glBindRenderbuffer(GL_RENDERBUFFER, _depthRenderbuffer);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8,
                          _backingWidth, _backingHeight);
    // Re-bind the colour renderbuffer: presentRenderbuffer: and any later
    // renderbufferStorage:fromDrawable: must target the colour buffer.
    glBindRenderbuffer(GL_RENDERBUFFER, _colorRenderbuffer);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT,
                              GL_RENDERBUFFER, _depthRenderbuffer);

    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
        fprintf(stderr, "[ios] screen framebuffer is incomplete "
                        "(color+depth %dx%d)\n",
                (int)_backingWidth, (int)_backingHeight);
        return NO;
    }

    _overlay = [[IOSOverlay alloc] init];
    if (![_overlay setup])
        _overlay = nil;

    [self bindScreenFramebuffer];
    glClearColor(0.0f, 0.0f, 0.0f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);

    [self layoutTouchControls];
    return YES;
}

- (void)teardownGraphics
{
    [_overlay teardown];
    _overlay = nil;
    if (_depthRenderbuffer) glDeleteRenderbuffers(1, &_depthRenderbuffer);
    if (_colorRenderbuffer) glDeleteRenderbuffers(1, &_colorRenderbuffer);
    if (_framebuffer) glDeleteFramebuffers(1, &_framebuffer);
    _depthRenderbuffer = 0;
    _colorRenderbuffer = 0;
    _framebuffer = 0;
}

- (void)bindScreenFramebuffer
{
    glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
    glViewport(0, 0, _backingWidth, _backingHeight);
}

- (void)presentRenderbuffer
{
    glBindRenderbuffer(GL_RENDERBUFFER, _colorRenderbuffer);
    if (![_context presentRenderbuffer:GL_RENDERBUFFER])
        IOS_Log("[ios] [game] presentRenderbuffer failed (drawable has no storage?)");
}

// CAEAGLLayer throws its backing store away when the app is backgrounded or the
// drawable changes size, so the renderbuffer has to be reallocated from the
// layer (Apple's documented approach) before drawing again. Runs on the game
// thread, which is the thread that owns the context.
- (BOOL)recreateDrawableStorage
{
    if (_context == nil || _framebuffer == 0 || _colorRenderbuffer == 0)
        return NO;

    if (self.layer == nil || ![self.layer isKindOfClass:[CAEAGLLayer class]]) {
        fprintf(stderr,
                "[ios] drawable storage rebuild: view layer is not a "
                "CAEAGLLayer\n");
        return NO;
    }

    if (![EAGLContext setCurrentContext:_context])
        return NO;

    glBindRenderbuffer(GL_RENDERBUFFER, _colorRenderbuffer);
    if (![_context renderbufferStorage:GL_RENDERBUFFER
                          fromDrawable:(CAEAGLLayer *)self.layer]) {
        fprintf(stderr, "[ios] drawable storage could not be recreated\n");
        return NO;
    }

    glBindFramebuffer(GL_FRAMEBUFFER, _framebuffer);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                              GL_RENDERBUFFER, _colorRenderbuffer);

    GLint width = 0;
    GLint height = 0;
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &width);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT,
                                 &height);
    if (width != _backingWidth || height != _backingHeight) {
        fprintf(stderr, "[ios] drawable resized to %dx%d (was %dx%d)\n",
                (int)width, (int)height, (int)_backingWidth,
                (int)_backingHeight);
    }
    _backingWidth = width;
    _backingHeight = height;

    // Reallocate the depth renderbuffer to the (possibly new) drawable size and
    // re-attach it; the old storage went away with the colour drawable.
    if (_depthRenderbuffer != 0) {
        glBindRenderbuffer(GL_RENDERBUFFER, _depthRenderbuffer);
        glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, width,
                              height);
        glBindRenderbuffer(GL_RENDERBUFFER, _colorRenderbuffer);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT,
                                  GL_RENDERBUFFER, _depthRenderbuffer);
    }

    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
        fprintf(stderr, "[ios] framebuffer incomplete after the drawable was "
                        "rebuilt\n");
        return NO;
    }

    [self bindScreenFramebuffer];
    return YES;
}

// Places the widgets relative to the current bounds so the layout adapts to
// the device and the current orientation.
- (void)layoutTouchControls
{
    const CGRect bounds = self.bounds;
    const CGFloat w = bounds.size.width;
    const CGFloat h = bounds.size.height;
    if (w <= 0.0 || h <= 0.0)
        return;

    const CGFloat unit = h * 0.115;   // base action-button radius
    const CGFloat pad = 24.0;

    IOSWidget &joy = _widgets[IOS_WIDGET_JOYSTICK];
    joy.radius = unit * 1.5;
    joy.cx = pad + joy.radius;
    joy.cy = h - pad - joy.radius;
    _knobX = joy.cx;
    _knobY = joy.cy;

    // Right thumb cluster: the face buttons plus Start, laid out like a
    // PlayStation pad with Cross (accelerate/sprint) filling the corner.
    IOSWidget &cross = _widgets[IOS_WIDGET_CROSS];
    cross.radius = unit * 1.15;
    cross.cx = w - pad - cross.radius;
    cross.cy = h - pad - cross.radius;

    IOSWidget &circle = _widgets[IOS_WIDGET_CIRCLE];
    circle.radius = unit * 0.80;
    circle.cx = w - pad - unit * 2.9;
    circle.cy = h - pad - unit * 1.9;

    IOSWidget &square = _widgets[IOS_WIDGET_SQUARE];
    square.radius = unit * 0.75;
    square.cx = w - pad - unit * 0.9;
    square.cy = h - pad - unit * 3.0;

    IOSWidget &triangle = _widgets[IOS_WIDGET_TRIANGLE];
    triangle.radius = unit * 0.70;
    triangle.cx = w - pad - unit * 3.1;
    triangle.cy = h - pad - unit * 0.7;

    IOSWidget &start = _widgets[IOS_WIDGET_START];
    start.radius = unit * 0.60;
    start.cx = w - pad - unit * 1.0;
    start.cy = h - pad - unit * 4.6;

    // Shoulder buttons sit where R1/L1 do on a gamepad: R1 (handbrake, lock-on)
    // above the face cluster under the right thumb, L1 (radio, look behind)
    // just above the joystick so the left thumb can reach it without moving.
    IOSWidget &r1 = _widgets[IOS_WIDGET_R1];
    r1.radius = unit * 0.65;
    r1.cx = w - pad - unit * 1.0;
    r1.cy = h - pad - unit * 6.1;

    IOSWidget &l1 = _widgets[IOS_WIDGET_L1];
    l1.radius = unit * 0.65;
    l1.cx = joy.cx;
    l1.cy = joy.cy - joy.radius - unit * 1.2;
}

@end

// ---------------------------------------------------------------------------
//  Touch input
// ---------------------------------------------------------------------------

static NSValue *IOS_TouchKey(UITouch *touch)
{
    return [NSValue valueWithPointer:(__bridge const void *)touch];
}

@interface IOSGameView (TouchInput)
- (int)widgetIndexAtPoint:(CGPoint)p;
- (void)publishPadState;
- (void)releaseTouches:(NSSet<UITouch *> *)touches;
@end

@implementation IOSGameView (TouchInput)

- (int)widgetIndexAtPoint:(CGPoint)p
{
    // Action buttons sit on top of the joystick's catch area.
    for (int i = IOS_WIDGET_COUNT - 1; i > IOS_WIDGET_JOYSTICK; i--) {
        const IOSWidget &w = _widgets[i];
        const CGFloat dx = p.x - w.cx;
        const CGFloat dy = p.y - w.cy;
        const CGFloat r = w.radius * 1.35;   // forgiving hit box
        if (dx * dx + dy * dy <= r * r)
            return i;
    }

    const IOSWidget &j = _widgets[IOS_WIDGET_JOYSTICK];
    const CGFloat dx = p.x - j.cx;
    const CGFloat dy = p.y - j.cy;
    const CGFloat r = j.radius * 1.6;        // floating-stick catch area
    if (dx * dx + dy * dy <= r * r)
        return IOS_WIDGET_JOYSTICK;

    return -1;
}

- (void)publishPadState
{
    const IOSWidget &joy = _widgets[IOS_WIDGET_JOYSTICK];
    const CGFloat range = joy.radius * 0.90;
    const CGFloat dead = joy.radius * 0.18;

    CGFloat dx = _knobX - joy.cx;
    CGFloat dy = _knobY - joy.cy;
    const CGFloat len = sqrtf((float)(dx * dx + dy * dy));

    if (len < dead) {
        dx = 0.0;
        dy = 0.0;
        _knobX = joy.cx;
        _knobY = joy.cy;
    } else {
        const CGFloat clamped = len > range ? range : len;
        const CGFloat nx = dx / len;
        const CGFloat ny = dy / len;
        dx = nx * clamped;
        dy = ny * clamped;
        _knobX = joy.cx + dx;
        _knobY = joy.cy + dy;
    }

    pthread_mutex_lock(&gPadMutex);
    gPadState.axisX = (float)(dx / range);
    gPadState.axisY = (float)(-dy / range);   // screen Y grows downwards
    for (int i = 1; i < IOS_WIDGET_COUNT; i++) {
        const int button = _widgets[i].button;
        if (button >= 0 && button < IOS_PADBTN_COUNT)
            gPadState.buttons[button] = _widgets[i].down;
    }
    gPadState.connected = true;
    pthread_mutex_unlock(&gPadMutex);
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    for (UITouch *touch in touches) {
        NSValue *key = IOS_TouchKey(touch);
        if (_touchOwners[key] != nil)
            continue;

        const int index = [self widgetIndexAtPoint:[touch locationInView:self]];
        if (index < 0)
            continue;

        _widgets[index].down = true;
        _touchOwners[key] = @(index);

        if (index == IOS_WIDGET_JOYSTICK) {
            _knobX = _widgets[index].cx;
            _knobY = _widgets[index].cy;
        }
    }
    [self publishPadState];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    for (UITouch *touch in touches) {
        NSNumber *owner = _touchOwners[IOS_TouchKey(touch)];
        if (owner == nil || owner.intValue != IOS_WIDGET_JOYSTICK)
            continue;

        const CGPoint p = [touch locationInView:self];
        _knobX = p.x;
        _knobY = p.y;
    }
    [self publishPadState];
}

- (void)releaseTouches:(NSSet<UITouch *> *)touches
{
    for (UITouch *touch in touches) {
        NSValue *key = IOS_TouchKey(touch);
        NSNumber *owner = _touchOwners[key];
        if (owner == nil)
            continue;

        const int index = owner.intValue;
        if (index >= 0 && index < IOS_WIDGET_COUNT)
            _widgets[index].down = false;
        [_touchOwners removeObjectForKey:key];

        if (index == IOS_WIDGET_JOYSTICK) {
            _knobX = _widgets[index].cx;
            _knobY = _widgets[index].cy;
        }
    }
    [self publishPadState];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    [self releaseTouches:touches];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    [self releaseTouches:touches];
}

- (void)drawTouchControls
{
    if (_overlay == nil)
        return;

    const CGRect bounds = self.bounds;
    if (bounds.size.width <= 0.0)
        return;
    const CGFloat scale = (CGFloat)_backingWidth / bounds.size.width;

    [_overlay beginFrameWithWidth:(CGFloat)_backingWidth
                          height:(CGFloat)_backingHeight];

    // Joystick: base ring plus knob.
    {
        const IOSWidget &joy = _widgets[IOS_WIDGET_JOYSTICK];
        [_overlay discX:joy.cx * scale y:joy.cy * scale
                 radius:joy.radius * scale r:1.0 g:1.0 b:1.0 a:0.14];
        [_overlay discX:_knobX * scale y:_knobY * scale
                 radius:joy.radius * 0.42 * scale r:1.0 g:1.0 b:1.0 a:0.26];
    }

    // Action buttons, brighter while held.
    for (int i = IOS_WIDGET_CROSS; i < IOS_WIDGET_COUNT; i++) {
        const IOSWidget &w = _widgets[i];
        const CGFloat alpha = w.down ? 0.58 : 0.22;
        [_overlay discX:w.cx * scale y:w.cy * scale radius:w.radius * scale
                      r:1.0 g:1.0 b:1.0 a:alpha];
    }

    [_overlay present];
}

@end

// ---------------------------------------------------------------------------
//  UIKit host
// ---------------------------------------------------------------------------

@interface IOSGameViewController : UIViewController
{
    IOSGameView *_gameView;
}
@property (nonatomic, readonly) IOSGameView *gameView;
@end

@implementation IOSGameViewController

@synthesize gameView = _gameView;

- (void)loadView
{
    _gameView = [[IOSGameView alloc] initWithFrame:CGRectMake(0.0, 0.0, 1024.0, 768.0)];
    _gameView.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _gameView.backgroundColor = [UIColor blackColor];
    self.view = _gameView;
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    // Pure CPU work (no GL), safe from the main thread.
    [_gameView layoutTouchControls];
}

- (BOOL)prefersStatusBarHidden
{
    return YES;
}

- (BOOL)prefersHomeIndicatorAutoHidden
{
    return YES;
}

- (BOOL)shouldAutorotate
{
    return YES;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations
{
    return UIInterfaceOrientationMaskLandscapeLeft |
           UIInterfaceOrientationMaskLandscapeRight;
}

- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation
{
    return UIInterfaceOrientationLandscapeRight;
}

@end

// ---------------------------------------------------------------------------
//  App delegate + game thread
// ---------------------------------------------------------------------------

static void *IOS_GameThread(void *arg);
static volatile bool gIOSQuitRequested = false;
static volatile bool gIOSPaused = false;

@interface IOSAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) IOSGameViewController *controller;
@end

@implementation IOSAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    self.controller = [[IOSGameViewController alloc] init];

    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    self.window.rootViewController = self.controller;
    [self.window makeKeyAndVisible];

    // The EAGL context, the screen framebuffer and the entire game loop live on
    // this thread; UIKit keeps the main thread.
    pthread_t thread;
    void *argument = (__bridge void *)self.controller.gameView;

    // reVC's render/streaming paths recurse deeply and the GL3 backend keeps
    // sizeable temporary buffers; iOS's 512 KiB default pthread stack is far too
    // small (the first symptom is a guard-page SIGSEGV/SIGBUS inside a deep
    // frame), so ask for 32 MiB explicitly.
    const size_t stackSize = (size_t)32 * 1024 * 1024;

    pthread_attr_t attributes;
    int status = pthread_attr_init(&attributes);
    if (status != 0) {
        IOS_Logf("[ios] pthread_attr_init failed: %d\n", status);
        return NO;
    }

    status = pthread_attr_setstacksize(&attributes, stackSize);
    if (status != 0) {
        IOS_Logf("[ios] pthread_attr_setstacksize(%lu) failed: %d\n",
                 (unsigned long)stackSize, status);
        pthread_attr_destroy(&attributes);
        return NO;
    }

    status = pthread_create(&thread, &attributes, IOS_GameThread, argument);
    pthread_attr_destroy(&attributes);

    if (status != 0) {
        IOS_Logf("[ios] failed to spawn the game thread: %d\n", status);
        return NO;
    }

    IOS_Logf("[ios] game thread started with a %lu MiB stack\n",
             (unsigned long)(stackSize / (1024 * 1024)));
    pthread_detach(thread);
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application
{
    // platform.h has no OSET_* events; the game thread just parks itself.
    gIOSPaused = true;
}

- (void)applicationWillEnterForeground:(UIApplication *)application
{
    gIOSPaused = false;
    // Coming back from the background the CAEAGLLayer has no backing store any
    // more; the game thread rebuilds the renderbuffer before its next frame.
    gIOSDrawableNeedsStorage = true;
}

- (void)applicationWillTerminate:(UIApplication *)application
{
    gIOSQuitRequested = true;
    HandleExit();
}

@end

// Entry point. Exported so an existing skeleton main() can call it instead of
// defining main() here (configure with -DIOS_EXTERNAL_SKELETON).
extern "C" int IOS_RunGame(void)
{
    return UIApplicationMain(0, __null, __null,
                             NSStringFromClass([IOSAppDelegate class]));
}

#if !defined(IOS_EXTERNAL_SKELETON)
int main(int argc, char *argv[])
{
    (void)argc;
    (void)argv;

    // 1. Get a log file before anything else can print: there is no console on
    //    a device, so stderr goes to <Documents>/reVC_ios_log.txt.
    const bool logOk = IOS_OpenLogFile();

    // 2. Turn crashes into readable backtraces in that log.
    IOS_InstallCrashHandlers();

    // 3. Report the launch environment (chdir, data/gta_vc.dat, Documents).
    IOS_LogStartupReport();
    if (!logOk)
        IOS_Log("[ios] continuing without a log file");

    fprintf(stderr, "[ios] entering UIApplicationMain\n");
    fflush(stderr);

    return IOS_RunGame();
}
#endif

// ---------------------------------------------------------------------------
//  Platform functions implementation (platform.h)
// ---------------------------------------------------------------------------

extern "C" {

double psTimer(void)
{
    return IOS_WallTime();
}

RwBool psInitialize(void)
{
    // Run from the app's Documents directory so reVC's relative asset paths
    // ("data/gta_vc.dat", "models/...") resolve inside the folder the user
    // populates through the Files app (UIFileSharingEnabled in Info.plist).
    const char *documents = _psGetUserFilesFolder();
    if (documents != __null && documents[0] != '\0') {
        if (chdir(documents) != 0)
            fprintf(stderr, "[ios] chdir(%s) failed\n", documents);
    }
    return TRUE;
}

void psTerminate(void)
{
}

void psCameraShowRaster(RwCamera *camera)
{
    // The frame loop (IOS_GameThread) presents the EAGL drawable after every
    // rsIDLE, and rw::gl3::showRaster is a no-op on iOS (see the
    // cmake/ios/librw-ios.patch shim), so there is nothing to flip here.
    (void)camera;
}

RwBool psCameraBeginUpdate(RwCamera *camera)
{
    static bool tracedFirstBegin = false;

    if (camera == __null) {
        IOS_Log("[ios] [init] RsCameraBeginUpdate: camera is NULL; skipping "
                "the frame (nothing will be drawn)");
        return FALSE;
    }

    // This used to be a stub that returned TRUE without beginning the camera.
    // librw only assigns rw::engine->currentCamera inside Camera::beginUpdate
    // (vendor/librw/src/camera.cpp, defaultBeginUpdateCB), so currentCamera
    // stayed NULL for the whole boot and the first CSprite2d::DrawRect of the
    // loading screen faulted at 0x190 in rw::gl3::im2DRenderPrimitive
    // (im2DSetXform does cam->frameBuffer with cam == NULL; frameBuffer sits at
    // offset 400 == 0x190 in rw::Camera). Go through RenderWare exactly like
    // glfw.cpp/sdl2.cpp do.
    if (RwCameraBeginUpdate(camera) == __null) {
        IOS_Log("[ios] [init] RsCameraBeginUpdate: RwCameraBeginUpdate failed");
        return FALSE;
    }

    if (!tracedFirstBegin) {
        tracedFirstBegin = true;
        IOS_Logf("[ios] [init] RsCameraBeginUpdate: first camera begun "
                 "(camera=%p); rw::engine->currentCamera is now set",
                 (void *)camera);
    }
    return TRUE;
}

RwImage *psGrabScreen(RwCamera *camera)
{
    (void)camera;
    return __null;
}

void psMouseSetPos(RwV2d *pos)
{
    (void)pos;
}

RwBool psSelectDevice(void)
{
    return TRUE;
}

RwMemoryFunctions *psGetMemoryFunctions(void)
{
    return __null;
}

RwBool psInstallFileSystem(void)
{
    return TRUE;
}

RwBool psNativeTextureSupport(void)
{
    return TRUE;
}

void _InputTranslateShiftKeyUpDown(RsKeyCodes* rs)
{
    (void)rs;
}

long _InputInitialiseMouse(bool exclusive)
{
    (void)exclusive;
    return 0;
}

void _InputShutdownMouse(void)
{
}

bool _InputMouseNeedsExclusive(void)
{
    return false;
}

void _InputInitialiseJoys(void)
{
}

void HandleExit(void)
{
    RsGlobal.quit = TRUE;
}

void _psSelectScreenVM(RwInt32 videoMode)
{
    (void)videoMode;
}

void InitialiseLanguage(void)
{
}

RwBool _psSetVideoMode(RwInt32 subSystem, RwInt32 videoMode)
{
    (void)subSystem;
    (void)videoMode;
    return TRUE;
}

RwChar** _psGetVideoModeList(void)
{
    return __null;
}

RwInt32 _psGetNumVideModes(void)
{
    return 1;
}

}

// ---------------------------------------------------------------------------
//  Game thread: owns the EAGL context and drives the skeleton
// ---------------------------------------------------------------------------
static void *IOS_GameThread(void *arg)
{
    IOSGameView *view = (__bridge IOSGameView *)arg;

    @autoreleasepool {
        IOS_Log("[ios] [game] stage: creating the ES 3.0 surface");

        if (![view setupGraphics]) {
            IOS_Log("[ios] [game] FAILED: could not create the ES 3.0 surface");
            gIOSQuitRequested = true;
            return __null;
        }

        const int width = (int)view->_backingWidth;
        const int height = (int)view->_backingHeight;
        IOS_Logf("[ios] [game] drawable %dx%d\n", width, height);

        // librw renders into "framebuffer 0". On EAGL that is not the visible
        // drawable (the usable target is the _framebuffer made in setupGraphics),
        // so point librw's default framebuffer at it. Without this every camera
        // and 2D draw went to an incomplete FBO and the screen stayed black even
        // though the loop presented.
#if defined(RW_GL3)
        rw::gl3::setScreenFramebuffer(view->_framebuffer);
        IOS_Logf("[ios] [init] librw framebuffer 0 -> EAGL FBO %u "
                 "(colour+depth %dx%d)\n",
                 (unsigned)view->_framebuffer, width, height);
#else
        IOS_Log("[ios] [init] WARNING: RW_GL3 is undefined; librw cannot be "
                "mapped onto the EAGL drawable framebuffer");
#endif

        // Validate everything RenderWare's GL3 device is going to consume: the
        // view/layer backing store, the current EAGL context and the drawable
        // size. A nil view/layer or a context owned by another thread is the
        // usual cause of a later SIGSEGV inside the graphics init.
        if (view == nil || view.layer == nil ||
            ![view.layer isKindOfClass:[CAEAGLLayer class]]) {
            IOS_Log("[ios] [game] FAILED: view/layer is not a CAEAGLLayer");
            gIOSQuitRequested = true;
            return __null;
        }
        EAGLContext *currentContext = [EAGLContext currentContext];
        if (currentContext == nil || currentContext != view.context) {
            IOS_Logf("[ios] [game] FAILED: EAGL context is not current on the "
                     "game thread (current=%p expected=%p)\n",
                     (__bridge void *)currentContext,
                     (__bridge void *)view.context);
            [view teardownGraphics];
            gIOSQuitRequested = true;
            return __null;
        }
        if (width <= 0 || height <= 0) {
            IOS_Logf("[ios] [game] FAILED: drawable size %dx%d is invalid\n",
                     width, height);
            [view teardownGraphics];
            gIOSQuitRequested = true;
            return __null;
        }

        // The GL3 backend's EngineOpenParams struct is not the same as reVC's
        // RwEngineOpenParams (which only has displayID): src/fakerw/fake.cpp
        // casts displayID to rw::EngineOpenParams* and copies it. Passing NULL
        // (as this backend used to) makes RwEngineOpen dereference address 0.
        // Fill a real struct with the drawable size, like glfw.cpp/sdl2.cpp do.
#if defined(RW_GL3)
        rw::EngineOpenParams engineOpenParams;
        memset(&engineOpenParams, 0, sizeof(engineOpenParams));
        engineOpenParams.window = (__bridge void *)view.layer;
        engineOpenParams.width = width;
        engineOpenParams.height = height;
        engineOpenParams.windowtitle = RsGlobal.appName;
        void *rwInitializeParam = &engineOpenParams;
        IOS_Logf("[ios] [game] EngineOpenParams: window(layer)=%p size=%dx%d "
                 "title=%s\n",
                 engineOpenParams.window, engineOpenParams.width,
                 engineOpenParams.height,
                 engineOpenParams.windowtitle != __null ?
                     engineOpenParams.windowtitle : "(null)");
#else
        // RW_GL3 is always defined by cmake/ios/IOSFunctions.cmake; keep this
        // branch only so the file still compiles if that ever changes.
        void *rwInitializeParam = __null;
        IOS_Log("[ios] [game] WARNING: RW_GL3 is not defined; "
                "RsRwInitialize receives no EngineOpenParams");
#endif

        RsGlobal.maximumWidth = width;
        RsGlobal.maximumHeight = height;
        RsGlobal.width = width;
        RsGlobal.height = height;

        IOS_Log("[ios] [game] stage: rsINITIALIZE");
        if (RsEventHandler(rsINITIALIZE, &RsGlobal) == rsEVENTERROR) {
            IOS_Log("[ios] [game] FAILED: RsEventHandler(rsINITIALIZE)");
            [view teardownGraphics];
            gIOSQuitRequested = true;
            return __null;
        }

        IOS_Log("[ios] [game] stage: rsRWINITIALIZE");
        if (RsEventHandler(rsRWINITIALIZE, rwInitializeParam) == rsEVENTERROR) {
            IOS_Log("[ios] [game] FAILED: RsEventHandler(rsRWINITIALIZE)");
            RsEventHandler(rsTERMINATE, __null);
            [view teardownGraphics];
            gIOSQuitRequested = true;
            return __null;
        }
        IOS_Log("[ios] [game] stage: rsRWINITIALIZE completed");

        // The desktop backends run a frontend state machine and only enter
        // CGame::Process once a game has been started. This thread has no such
        // state machine, so boot straight into the game here. Skipping this was
        // the CTheZones::Update +12 SIGSEGV: the first Idle ran with no player.
        if (!gIOSAssetsPresent) {
            IOS_Log("[ios] [game] FAILED: data/gta_vc.dat is missing; copy the "
                    "GTA VC assets into Documents and relaunch");
            RsEventHandler(rsRWTERMINATE, __null);
            [view teardownGraphics];
            gIOSQuitRequested = true;
            return __null;
        }

        IOS_Log("[ios] [game] stage: IOS_InitialiseGame (boot straight into the game)");
        if (!IOS_InitialiseGame()) {
            IOS_Log("[ios] [game] FAILED: IOS_InitialiseGame");
            RsEventHandler(rsRWTERMINATE, __null);
            [view teardownGraphics];
            gIOSQuitRequested = true;
            return __null;
        }
        IOS_Log("[ios] [init] IOS_InitialiseGame returned true "
                "(CGame::Initialise completed, world/player ready)");
        IOS_Log("[ios] [game] stage: game initialised");

        bool quit = false;
        bool presentedAny = false;
        unsigned long frame = 0;

        IOS_Log("[ios] [loop] entering the frame loop (first frame follows)");
        while (!quit && !gIOSQuitRequested && !RsGlobal.quit) {
            @autoreleasepool {
                if (gIOSPaused) {
                    struct timespec req = {0, 100000000}; // 100ms
                    nanosleep(&req, __null);
                    continue;
                }

                // UIKit dropped the drawable while the app was in the
                // background; nothing can be presented until the renderbuffer
                // points at fresh storage again.
                if (gIOSDrawableNeedsStorage) {
                    gIOSDrawableNeedsStorage = false;
                    IOS_Log("[ios] [game] stage: rebuilding the drawable storage");
                    if (![view recreateDrawableStorage])
                        IOS_Log("[ios] [game] FAILED: drawable storage rebuild");
                }

                // Frames 1-3 log every step, later frames a heartbeat every 60
                // so a black screen can be told apart from a stalled loop: the
                // [ios] [loop] lines come from Idle() inside rsIDLE, these
                // lines bracket that call and the present.
                const bool traceFrame = frame < 3 || (frame % 60) == 0;
                if (traceFrame)
                    IOS_Logf("[ios] [game] frame %lu: bindScreenFramebuffer + rsIDLE\n", frame);

                [view bindScreenFramebuffer];

                RsEventHandler(rsIDLE, (void *)(intptr_t)true);

                if (RsGlobal.quit)
                    break;

                if (traceFrame)
                    IOS_Logf("[ios] [game] frame %lu: rsIDLE returned, overlay + present\n", frame);

                [view drawTouchControls];
                [view presentRenderbuffer];

                if (!presentedAny) {
                    presentedAny = true;
                    IOS_Logf("[ios] [loop] frame %lu: first frame presented to "
                             "the EAGL drawable (fbo=%u %dx%d)\n",
                             frame, (unsigned)view->_framebuffer,
                             (int)view->_backingWidth,
                             (int)view->_backingHeight);
                }

                if (traceFrame)
                    IOS_Logf("[ios] [game] frame %lu: presented (first frames / heartbeat)\n", frame);
                frame++;
            }
        }

        IOS_Log("[ios] [game] stage: leaving the frame loop");
        IOS_Log("[ios] [game] stage: rsRWTERMINATE");
        RsEventHandler(rsRWTERMINATE, __null);
        IOS_Log("[ios] [game] stage: rsTERMINATE");
        RsEventHandler(rsTERMINATE, __null);
        IOS_Log("[ios] [game] stage: tearing down the graphics surface");
        [view teardownGraphics];
        IOS_Log("[ios] [game] stage: finished");
    }

    return __null;
}

// ---------------------------------------------------------------------------
//  Optional GLFW compatibility shim
// ---------------------------------------------------------------------------
//
//  vendor/librw offers its GL3 renderer with either the GLFW or the SDL2
//  gfxlib (see vendor/librw/CMakeLists.txt) and both resolve GL entry points
//  through that library. iOS ships neither, so if librw's GL3 backend turns out
//  to reference GLFW symbols, build with -DREVC_IOS_GLFW_SHIM=ON and they are
//  satisfied from the OpenGLES framework instead.
#if defined(REVC_IOS_GLFW_SHIM)

extern "C" {

void *glfwGetProcAddress(const char *name)
{
    static void *image = __null;
    if (image == __null) {
        image = dlopen("/System/Library/Frameworks/OpenGLES.framework/OpenGLES",
                       RTLD_LAZY | RTLD_LOCAL);
    }
    if (image == __null || name == __null)
        return __null;
    return dlsym(image, name);
}

void glfwSwapInterval(int interval)
{
    (void)interval;
}

double glfwGetTime(void)
{
    return IOS_WallTime();
}

}

#endif

#endif // defined(IOS)
