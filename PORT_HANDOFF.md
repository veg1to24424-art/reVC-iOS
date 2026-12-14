
# reVC\-iOS — Project Handoff for Cline

> **Purpose:** This file gives Cline the mission and essential context for this repository. It is not a rigid checklist, a historical changelog, or a list of files Cline is allowed to read. The user will provide the latest build/device logs separately in each task prompt.

## 1\. The goal

Turn this repository into a **stable, properly playable native iOS port of reVC &#40;GTA Vice City&#41;**\.

The goal is the actual game running on a real iPhone: successful startup, game\-data loading, rendering, audio, touch/controller input, and stable gameplay\. Producing an IPA or getting a green GitHub Actions build is only an intermediate milestone\.

The user is new to native iOS porting and is developing with VS Code, Cline, a free DeepSeek API, GitHub, and GitHub Actions\. Do not expect the user to know which source files, subsystems, or technical causes need investigation\. Bring the engineering judgment\.

## 2\. How development and testing actually work

The user works locally in VS Code with Cline\. The normal handoff is:

1. Cline reads this file and the user’s current task prompt, including any newly pasted device/build logs\.
2. Cline investigates the repository and makes a coherent set of technically justified changes\.
3. Cline reviews its changes, runs whatever local validation is practical, and reports what it changed and what remains unverified\.
4. The user reviews the changes, stages/commits them, and pushes to GitHub\.
5. GitHub Actions builds and packages the iOS IPA\.
6. The user sideloads the IPA onto their iPhone and tests it\.
7. The user gives Cline the resulting log/crash report for the next task\.

**The user owns Git operations, pushing, GitHub Actions runs, sideloading, and physical\-device testing\.** Do not assume you can operate the user’s iPhone or independently confirm device behavior\. Do not push, commit, reset branches, or rewrite Git history unless the user explicitly asks\.

Cline should finish a meaningful batch of work and hand it back\. It does not need to run an artificial endless loop, repeatedly ask the user what to inspect, or attempt to control the user’s release/testing process\.

## 3\. Repository context

- Repository: `veg1to24424-art/reVC-iOS`
- Main working branch: `miami`
- This is a native iOS adaptation of the reVC `miami` source tree\.
- The project is primarily C/C\+\+ with an Objective\-C\+\+ iOS platform layer\.
- The iOS graphics path currently uses **OpenGL ES 3\.0**, RenderWare/librw’s GL3 backend, `CAEAGLLayer`, and `EAGLContext`\.
- The iOS application/platform implementation is in `src/skel/ios.mm`\.
- Game\-side code is under `src/` and includes the original reVC subsystems\.
- `vendor/librw` is a Git submodule with iOS\-specific changes carried by `cmake/ios/librw-ios.patch`\.
- Audio is configured around Apple’s **OpenAL** implementation\.
- Touch controls are bridged from the iOS overlay into the game’s pad/input code\.
- The iOS build and unsigned IPA packaging are handled by `.github/workflows/ios-build.yml` and the CMake iOS support under `cmake/ios/`\.

These are starting points, not boundaries\. Verify the current implementation before relying on any detail\. The repository may have changed since this file was written\.

## 4\. Your engineering freedom

You have broad permission to investigate and modify the project as needed to achieve the goal\.

- You may inspect the **entire repository**: `src/`, `vendor/`, `cmake/`, `.github/`, platform code, build scripts, patches, configuration, and documentation\.
- Do not obey old instructions that prohibit repository\-wide searches or restrict you to named files\.
- Trace execution across files and subsystems\. A crash in one function may originate from earlier initialization, bad data, an ABI mismatch, memory corruption, or a platform assumption elsewhere\.
- Compare against upstream reVC, upstream librw, other platform backends, Apple platform behavior, and relevant documentation when that helps establish the correct implementation\.
- Find related defects rather than fixing only the exact line named in a log\.
- Refactor or replace an inadequate implementation when there is a sound engineering reason\.
- Make sensible technical decisions without asking the user to choose between implementation details they are not equipped to evaluate\.
- You may improve diagnostics, build configuration, architecture, error handling, and documentation when useful\.

Do not create agents, skills, elaborate project\-management systems, or extra documentation just for the sake of it\. Use the tools and workflow already available in the repository\. Keep persistent notes only when they materially help the next session\.

## 5\. Engineering standards

Treat this as a real platform port, not a compile\-fixing exercise\.

Investigate and account for iOS/ARM64\-specific behavior, including &#40;where relevant&#41;:

- ABI, calling conventions, symbol linkage, structure layout, alignment, and packing\.
- Pointer validity, object lifetime, memory ownership, buffer bounds, and undefined behavior\.
- Thread creation, stack size, synchronization, and UIKit/EAGL thread\-affinity requirements\.
- Application lifecycle, backgrounding, foregrounding, and graphics drawable recreation\.
- OpenGL ES 3\.0 versus desktop OpenGL differences and framebuffer/presentation behavior\.
- Audio API and extension differences between Apple’s OpenAL and other OpenAL implementations\.
- Case\-sensitive filesystem behavior, sandbox paths, asset discovery, and file permissions\.
- Configuration/data parsing, initialization order, missing assets, and assumptions inherited from desktop builds\.
- Touch controls, controller state, frame timing, performance, and resource cleanup\.
- CMake, SDK/compiler compatibility, linking, frameworks, packaging, and IPA structure\.

Prefer fixes to root causes\. Do not silence a crash by skipping important game functionality, ignoring failed initialization, returning fake success, disabling a subsystem, or adding arbitrary guards without understanding the failure\. A graceful fallback is appropriate only when it is intentional, safe, and preserves a valid game state\.

Preserve expected reVC gameplay and behavior\. Keep platform\-specific changes isolated where practical, and avoid breaking Windows, Android, Linux, or macOS paths\.

### librw submodule rule

`vendor/librw` is a submodule\. Its iOS\-specific modifications are represented by `cmake/ios/librw-ios.patch`\.

Before changing librw, inspect the current submodule state and patch workflow\. Preserve the iOS patch, correctly export any intended changes back into the patch, maintain its expected line endings/encoding, and verify that it applies cleanly to the intended submodule revision\. Do not accidentally leave the submodule dirty or lose existing iOS modifications\. Follow the repository’s actual current workflow if it has evolved\.

## 6\. Build and verification truth

Use local build tools and repository scripts when available\. Inspect actual compiler/linker output; do not rely only on a final success line\.

Be precise about verification\. These are different milestones:

- Source edited\.
- Relevant code reviewed\.
- Local checks passed\.
- iOS target compiled\.
- GitHub Actions build passed\.
- IPA packaged correctly\.
- IPA installed on a device\.
- App launched on a device\.
- Game data loaded and initialization completed\.
- Rendering works\.
- Audio works\.
- Controls work\.
- Gameplay is stable\.

Never claim a later milestone based on an earlier one\. In particular, **a successful CI build or IPA package does not prove that the app launches or works on an iPhone**\.

If physical\-device testing is needed, explain exactly what the user should test and which log/report to provide\. Continue with all useful source\-level and build\-level verification that is possible without the device\.

## 7\. Known project\-specific context — verify before relying on it

The repository has accumulated iOS\-specific work in areas including:

- UIKit application startup and a dedicated game thread\.
- EAGL/OpenGL ES 3\.0 setup and RenderWare/librw integration\.
- iOS filesystem/Documents handling for game assets\.
- OpenAL initialization\.
- On\-screen touch controls\.
- Startup, initialization, rendering, and crash diagnostics\.
- Unsigned IPA packaging through GitHub Actions\.

Some historical documentation describes these as completed or fixed\. That does **not** prove they are correct or still match the current source\. Inspect the implementation and use current logs as evidence\.

This handoff intentionally contains **no device crash logs, build errors, or temporary failure reports**\. Those belong only in the user’s current task prompt\. Treat the latest evidence pasted into that prompt as authoritative; do not rely on logs from older conversations or infer that a previously observed failure is still present\.

## 8\. How to handle the user’s log/task prompt

When the user supplies a build error, device log, crash report, screenshot, or symptom:

1. Read the entire supplied evidence, not just the final error line\. Identify the last successful stage, first failure, exception/signal, fault address, relevant registers, and any available stack frames\.
2. Check the current source and build configuration in the local workspace\. Do not assume the GitHub copy or this handoff exactly matches the user’s uncommitted working tree\.
3. Trace the failing path and investigate the upstream cause, including callers, dependencies, data/assets, platform differences, and earlier corruption where appropriate\.
4. Use the log as evidence, not as an instruction to edit only the named function\.
5. Implement the best justified fix and address closely related defects that are clearly part of the same problem\.
6. Review the complete diff and run practical validation\. Do not spend the user’s time on unnecessary broad rewrites unrelated to the goal\.
7. Hand back the work in a state the user can review and commit\.

Do not stop after merely explaining the crash or listing possible causes\. The expected result is actual code/configuration improvements whenever a sound fix can be made\. If the evidence is insufficient to prove one cause, investigate what can be established, improve diagnostics if needed, and clearly say what specific new device evidence would distinguish the remaining possibilities\. Do not invent certainty\.

## 9\. How to hand work back

When you are ready for the user to review and push, give a concise report:

- **What was wrong:** the confirmed root cause&#40;s&#41;, separating facts from remaining hypotheses\.
- **What you changed:** important files and the purpose of the changes\.
- **Validation:** exact checks/build commands run and their actual results\.
- **Not verified:** anything requiring GitHub Actions or the physical iPhone\.
- **Next user action:** whether to review/commit/push and, after testing, which log or symptom to bring back\.

Do not ask the user to stage, commit, or push after every tiny edit\. Do not claim the app is fixed unless the relevant behavior has actually been tested\.

## 10\. Final objective

Deliver a native iOS reVC build that can be installed, launched, initialize the user’s legally obtained GTA Vice City game data, render the game correctly, play audio, accept touch/controller input, and sustain real gameplay on the user’s iPhone\.

Use your engineering judgment and take initiative\. The user supplies the device evidence and controls the build/test cycle\. Your job is to make the source and project better in every meaningful way you can, then hand back a coherent result\.