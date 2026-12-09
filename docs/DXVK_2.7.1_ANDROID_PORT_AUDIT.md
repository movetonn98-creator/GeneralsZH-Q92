# DXVK 2.7.1 Android port audit

Date: 2026-12-09

Target branch: `dxvk-2.7.1-android-port`

Candidate DXVK source:
- Repository: `generalsx-project/dxvk`
- Commit: `6f3a758f7982fc51a5ddd41f316aef13c6dd1285`
- Release marker: `2.7.1`

This is an audit note, not a claim that the Android port is complete. The superproject gitlink still points at DXVK 2.6.0 and must not be advanced until the Android changes are rebased and validated.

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

## Correctness and concurrency candidates

### Resource allocation pool locking

Files inspected: `src/dxvk/dxvk_memory.cpp`, `src/dxvk/dxvk_memory.h`.

- The pool's intrusive free list (`DxvkResourceAllocationPool::alloc/recycle`) has no internal mutex.
- Normal `allocateMemory()` and `allocateDedicatedMemory()` paths hold `DxvkMemoryAllocator::m_mutex`.
- `importBufferResource()` and `importImageResource()` call `m_allocationPool.create()` without taking that mutex in 2.7.1.
- The existing project patch adds locking to those imports and to sparse page-table allocation paths. This is a strong candidate to port, but every call path into `createAllocation(DxvkSparsePageTable*)` must be traced before adding locks to avoid recursive locking (the allocator mutex is not assumed recursive).

### ARM refcount ordering

The old project patches address acquire-only increments/decrements without a matching release/acquire synchronization pair. The same patterns remain visible in 2.7.1 in:
- `DxvkResourceAllocation` (`dxvk_memory.h`)
- `DxvkGpuEvent` and `DxvkEvent` (`dxvk_gpu_event.h`)
- `DxvkGpuQuery` and `DxvkQuery` (`dxvk_gpu_query.h`)
- `DxvkLatencyTracker` (`dxvk_latency.h`)
- `DxvkSampler` (`dxvk_sampler.h`)
- `DxvkPagedResource` (`dxvk_sparse.h`)

The old audit patch is not automatically portable: class layouts and surrounding code changed. Port each refcount pair only after checking its destruction/recycle path and the required C++ memory-order semantics. Do not treat a defensive free-list corruption guard as a substitute for fixing the ownership race.

### Sparse-page allocation failure

- 2.7.1 disables sparse features if the adapter lacks the sparse queue/features.
- However, `DxvkMemoryAllocator::createSparsePage()` can still return null if the actual memory allocation fails.
- `DxvkSparsePageAllocator::setCapacity()` currently pushes returned pages into a vector and dereferences them in the sort comparator. A null result can therefore still become a crash.
- The old null-page guard is a reasonable independent candidate. Its capacity accounting and failure behavior must be tested before porting.

## Presentation behavior

The old Android suboptimal/present-transform patch needs a fresh comparison against 2.7.1 `dxvk_presenter.cpp`. The new presenter has changed substantially. Do not apply the old patch by matching line numbers alone. In particular, preserve the distinction between `VK_SUBOPTIMAL_KHR` (usable image, but suboptimal surface) and out-of-date/device-loss errors, and verify the chosen transform against Android's surface capabilities and SDL input orientation.

## Port order

1. Rebase only required packaging changes: unversioned DXVK sonames and Android SDL3 library name.
2. Rebase the project-specific `libvulkad.so` loader selection only after verifying shim staging and initialization order.
3. Port allocator locking and ARM refcount fixes with call-path review.
4. Port sparse allocation failure handling.
5. Re-evaluate the Android surface wait and present-transform changes separately; do not bundle speculative workarounds into the minimal port.
6. Add opt-in D3D9 call tracing as a separate diagnostics change, keeping normal release logging unchanged.
7. Run static patch/apply checks, then one Android Actions build. Do not move the DXVK gitlink before the patch stack and packaging checks pass.

No source patches were applied to the DXVK submodule in this audit step. No workflow was started.


## Newly found build-pipeline blockers

Files inspected: `cmake/dx8.cmake`, `scripts/build/android/build-android-zh.sh`, `scripts/build/android/stage-dxvk-native-1.9.2b.sh`, `scripts/build/android/package-android-zh.sh`.

1. **The current Android build does not ship the DXVK it just compiled.** After `cmake --build`, `build-android-zh.sh` unconditionally runs `stage-dxvk-native-1.9.2b.sh`, whose purpose is to replace the build-tree `libdxvk_d3d8.so` and `libdxvk_d3d9.so` with the donor DXVK Native 1.9.2b pair. The verification immediately afterward explicitly requires the string `DXVK v1.9.2`. Therefore a successful build on this branch would still package 1.9.2b, not 2.7.1. This staging step and its version assertions must be replaced before a meaningful 2.7.1 device test.
2. **The Android CMake patch loop does not apply the base Android patch or the Turnip-loader patch.** The explanatory comments mention `dxvk-android.patch` and `dxvk-ios.patch`, but the actual `foreach(DXVK_PATCH_NAME ...)` list begins with `dxvk-vulkan11-adaptive.patch` and contains neither `dxvk-android.patch` nor `dxvk-android-turnip-loader.patch`. There is no `git apply` invocation for either elsewhere in the Android block. The old 1.9.2b donor staging currently masks this missing integration.
3. **The packaging script already expects the custom Turnip shim.** `package-android-zh.sh` stages `turnip-shim/libvulkad.so`, `libhook_impl.so`, and `libmain_hook.so`, plus the Mesa `libvulkan_freedreno.so` driver. The DXVK 2.7.1 loader patch must be wired into the actual patch application sequence and checked against this exact packaging/initialization flow.

These are release-blocking integration defects, not DXVK source-code defects. The next implementation work must first make the build output and staged APK use the same freshly built DXVK 2.7.1 libraries, then apply the Android soname/SDL3 and project Turnip-loader changes to the actual submodule source. Only then is it useful to spend CI time on runtime compatibility fixes.
