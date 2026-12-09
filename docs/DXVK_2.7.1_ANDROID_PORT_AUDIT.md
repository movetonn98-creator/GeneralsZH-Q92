# DXVK 2.7.1 Android port audit

Date: 2026-12-09

Target branch: `dxvk-2.7.1-android-port`

Candidate DXVK source:
- Repository: `generalsx-project/dxvk`
- Commit: `6f3a758f7982fc51a5ddd41f316aef13c6dd1285`
- Release marker: `2.7.1`

This document tracks the in-progress Android port. The superproject gitlink now pins the candidate commit above, and `.gitmodules` tracks the DXVK `master` branch. The Android patch set is applied at CMake configure time; it is not committed into the DXVK submodule itself.

## CI attempt #110 (2026-12-09)

- Run: `48336846748` on this branch, preset `android-vulkan`.
- Failure occurred in `Validate Android build scripts`, before CMake configuration or compilation.
- Exact failure: `git apply --check` rejected `Patches/dxvk-2.7.1-android.patch` at `src/vulkan/vulkan_loader.cpp:12`.
- The target file's `dllNames` declaration is at line 13 in the pinned DXVK source; the patch hunk header was off by one. The hunk start was corrected from line 12 to line 13 in commit `0826793`.
- This correction is not yet confirmed by a successful preflight. The next CI run must validate all five patches before any compilation is considered proven.
- A post-job checkout cleanup warning also reported `No url found for submodule path 'upstream' in .gitmodules`. It occurred after the job had already failed and is not the cause of #110. Investigate separately if it persists; do not confuse it with the build failure.

## Confirmed 2.7.1 behavior

### Logging

Files inspected: `src/util/log/log.cpp`, `src/util/log/log.h`.

- `DXVK_LOG_LEVEL` is read by `Logger::getMinLogLevel()`; accepted values include `trace`, `debug`, `info`, `warn`, `error`, and `none`.
- `DXVK_LOG_PATH` is read by `Logger::getFileName()`. It is a directory prefix, not a complete filename. DXVK appends the executable basename and logger-specific filename (for D3D9, `d3d9.log`).
- For non-Windows/native builds, messages are written to `std::cerr`. If a log file can be opened, messages are also flushed to that file.
- This is not Android Logcat integration. Whether stderr is captured by the app's existing log pipeline depends on the launcher/process setup.
- Setting trace level enables trace messages that DXVK code actually emits. It does not automatically trace every D3D9 API call. Per-call D3D9 tracing requires instrumentation in the D3D9 implementation.

### Android library naming and SDL3

Files inspected: `meson.build`, `src/wsi/sdl3/wsi_platform_sdl3.cpp`, `src/wsi/sdl3/wsi_window_sdl3.cpp`.

- The existing Android patch's Meson change to omit the shared-library version suffix remains necessary in principle: APK `jniLibs` packaging should stage plain `libdxvk_d3d8.so` and `libdxvk_d3d9.so`, not rely on desktop symlink chains.
- SDL3 WSI currently loads `libSDL3.so.0` on non-Apple Unix. The Android build stages `libSDL3.so`, so an explicit Android filename branch is required.
- The SDL3 window-size implementation already uses `SDL_GetWindowSizeInPixels()` in 2.7.1. The old iOS patch's pixel-size hunk should not be carried over as if it were still missing.
- The old Android patch also contains an Android-only wait loop before `SDL_Vulkan_CreateSurface()`. This was motivated by a reported surface timing race, but it is a behavioral workaround, not a generic packaging requirement. Keep it out of the initial port until the current SDL3/Android lifecycle path is checked against the Q92 code.

### Turnip loader shim

Files inspected: `src/vulkan/vulkan_loader.cpp`, superproject `Patches/dxvk-android-turnip-loader.patch`, `cmake/turnip-vulkan-shim.cmake`.

- Unpatched DXVK 2.7.1 tries `libvulkan.so` and `libvulkan.so.1` on non-Windows platforms.
- This project has a custom `libvulkad.so` shim and a dedicated linker-namespace/HAL interposer. The existing patch's intent is therefore project-specific, not a general Android requirement.
- The old patch context must be rebased to 2.7.1. Before applying it, confirm the APK stages the shim and initializes its linker namespace/interposer before DXVK constructs its Vulkan loader.
- Do not replace the system loader path globally or assume `libvulkad.so` exists on other Android devices/build variants.
- The Q92 launch path is ordered correctly in `Core/Main/SDL3Main.cpp`: it checks for a preloaded vendor Vulkan HAL, calls `TryLoadTurnipVulkanShim()` and verifies `q92_turnip_shim_status()`, then calls `SDL_Vulkan_LoadLibrary("libvulkad.so")`. DXVK is loaded later, so its own `LoadLibraryA("libvulkad.so")` sees the already-preflighted shim.

## Correctness and concurrency candidates

### Resource allocation pool locking

Files inspected: `src/dxvk/dxvk_memory.cpp`, `src/dxvk/dxvk_memory.h`.

- The pool's intrusive free list (`DxvkResourceAllocationPool::alloc/recycle`) has no internal mutex.
- Normal `allocateMemory()` and `allocateDedicatedMemory()` paths hold `DxvkMemoryAllocator::m_mutex`.
- `importBufferResource()` and `importImageResource()` call `m_allocationPool.create()` without taking that mutex in 2.7.1.
- The new 2.7.1 patch adds locking to both imports and the sparse page-table allocation paths. The lock is scoped around pool creation only; the patched paths do not call back into `allocateMemory()` while holding the same mutex.

### ARM refcount ordering

The old project patches address acquire-only increments/decrements without a matching release/acquire synchronization pair. The same patterns remain visible in 2.7.1 in:
- `DxvkResourceAllocation` (`dxvk_memory.h`)
- `DxvkGpuEvent` and `DxvkEvent` (`dxvk_gpu_event.h`)
- `DxvkGpuQuery` and `DxvkQuery` (`dxvk_gpu_query.h`)
- `DxvkLatencyTracker` (`dxvk_latency.h`)
- `DxvkSampler` (`dxvk_sampler.h`)
- `DxvkPagedResource` (`dxvk_sparse.h`)

The old audit patch is not automatically portable: class layouts and surrounding code changed. The new 2.7.1 patch was rebuilt around the current classes and uses the standard relaxed-increment, release-decrement, final-release acquire-fence pattern. Each final-release path was checked against its actual delete/free/recycle operation.

### Sparse-page allocation failure

- 2.7.1 disables sparse features if the adapter lacks the sparse queue/features.
- However, `DxvkMemoryAllocator::createSparsePage()` can still return null if the actual memory allocation fails.
- `DxvkSparsePageAllocator::setCapacity()` currently pushes returned pages into a vector and dereferences them in the sort comparator. A null result can therefore still become a crash.
- The new 2.7.1 sparse guard stops growth at the first failed page allocation and sets the recorded capacity to the number of pages actually retained. Runtime allocation-failure behavior still needs testing.

## Presentation behavior

The new `dxvk-2.7.1-android-presenter.patch` is rebased against the actual 2.7.1 presenter. It accepts `VK_SUBOPTIMAL_KHR` as a usable image without marking the swapchain dirty, prefers identity transform when supported, and otherwise uses the surface's current transform. This preserves SDL input orientation because DXVK does not rotate its viewport for Android pre-rotation. The selected and supported transforms are logged for device diagnosis.

## Port status

The following five patches are now in the superproject and are applied idempotently by the Android CMake configure step:

1. `Patches/dxvk-2.7.1-android.patch`
   - Builds Android libraries with unversioned filenames and SONAMEs.
   - Uses `libSDL3.so` for Android's packaged SDL3 runtime.
   - Uses a one-entry loader array for `libvulkad.so`, the Q92 Turnip namespace shim. This avoids a null second array entry.
   - Does not carry over the old SDL surface wait workaround or the already-obsolete iOS pixel-size hunk.
2. `Patches/dxvk-2.7.1-android-presenter.patch`
   - Treats `VK_SUBOPTIMAL_KHR` as a usable image instead of recreating the swapchain repeatedly.
   - Uses the surface's current transform only when identity is unsupported, and logs both values for device diagnosis.
3. `Patches/dxvk-2.7.1-arm-refcount-order.patch`
   - Ports the release/acquire refcount pattern to allocation, event, query, latency, sampler, and paged-resource objects.
   - Uses relaxed increments, release decrements, and an acquire fence only on the final release.
4. `Patches/dxvk-2.7.1-resource-pool-locking.patch`
   - Protects sparse page-table and imported-resource allocation-pool mutations with the allocator mutex.
   - The lock is scoped around pool creation, avoiding holding it across later Vulkan work.
5. `Patches/dxvk-2.7.1-sparse-null-page.patch`
   - Stops sparse capacity growth when page allocation fails and keeps the recorded capacity consistent with the pages actually allocated.

The old 29-patch Android list from the DXVK 2.6-era source has been removed from the 2.7.1 configure path rather than being applied blindly. In particular, the Mali-G76 workarounds are not being carried into the Adreno 620 Q92 build. Additional fixes will be ported only if they are relevant and verified against 2.7.1.

## Build and packaging integration

Files changed: `cmake/dx8.cmake`, `scripts/build/android/build-android-zh.sh`, `.github/workflows/build-android.yml`, `.gitmodules`.

- The superproject gitlink now points to `6f3a758f7982fc51a5ddd41f316aef13c6dd1285`, the DXVK 2.7.1 candidate. `.gitmodules` now tracks the fork's `master` branch.
- CMake checks that the checked-out submodule HEAD equals that exact commit before configuring the Android build.
- The build script no longer invokes `stage-dxvk-native-1.9.2b.sh`; it explicitly builds `dxvk_d3d8_install` and validates AArch64, plain SONAMEs, D3D exports, the D3D8-to-D3D9 dependency, and the SDL3 soname string.
- CMake no longer runs the old versioned-library copy fallback. The freshly built Meson outputs are copied directly to the APK staging root.
- The GitHub Actions build now explicitly includes `dxvk_d3d8_install`, validates the unversioned SONAMEs, and uses a DXVK 2.7.1 artifact name.
- `package-android-zh.sh` already stages the DXVK files from the CMake build root and needs no donor-library path.
- The old donor staging script remains in the repository for history, but neither the local build script nor the active workflow calls it.

## Remaining verification

- The patch files' unified-diff hunk counts were checked, and their target code was compared against the candidate source. A real `git apply --check` against a local checkout has not yet been run in this environment.
- No Android compilation or GitHub Actions run has been started. The first Actions run should happen only after the patch application and workflow/static checks are confirmed.
- The loader's static initialization order is now verified against `SDL3Main.cpp`; an on-device test is still required to confirm the packaged shim, linker namespace, and DXVK loader cooperate at runtime.
- D3D9 per-call tracing remains a separate diagnostics task; `DXVK_LOG_LEVEL=trace` alone does not trace every D3D9 API call.
