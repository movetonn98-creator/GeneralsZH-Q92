# DirectX 8 headers and rendering backend selection
# GeneralsX @build BenderAI 10/02/2026 - Session 18
# Fighter19's approach: Fetch ONE OR THE OTHER, never both
#
# On Windows: Use min-dx8-sdk (minimal Windows DirectX headers + libs)
# On Linux:   Use DXVK native pre-built tarball (DirectX→Vulkan translation)
# On macOS:   Build DXVK from source using Meson + MoltenVK (DirectX→Metal bridge)
#
# CRITICAL: Mixing headers causes conflicts - dx8-src has incomplete types,
# DXVK has full DirectX8+Wine headers. Compiler picks first path = wrong headers.
#
# macOS DXVK build (Session 61, 24/02/2026):
#   DXVK 2.6 builds natively on macOS arm64 via its "native" build mode.
#   macOS fixes are maintained in the DXVK fork history consumed by this build.
#   This project no longer applies local patch scripts during configure/build.
#
# Reference: docs/WORKDIR/lessons/2026-02-LESSONS.md (historical patch rationale)

set(DXVK_VERSION "v2.7.1")

if(SAGE_USE_DX8)
  # Windows: Fetch min-dx8-sdk for native DirectX 8
  FetchContent_Declare(
    dx8
    GIT_REPOSITORY https://github.com/TheSuperHackers/min-dx8-sdk.git
    GIT_TAG        7bddff8c01f5fb931c3cb73d4aa8e66d303d97bc
  )
  FetchContent_MakeAvailable(dx8)
  message(STATUS "Using DirectX 8 SDK (Windows native)")

  # GeneralsX @bugfix Android port 16/09/2026 min-dx8-sdk's own CMakeLists.txt
  # does `if(MINGW) target_link_libraries(d3d8lib INTERFACE d3dx8d) endif()`,
  # assuming a MinGW consumer wants its libd3dx8d.a auto-linked. That import
  # lib's DLL name is literally "d3dx8d.dll" -- the DirectX SDK's debug
  # redistributable, which no real Windows install ships -- so a build linked
  # against it fails to start on any real machine. GeneralsMD/Code/CompatLib
  # already builds a real, from-source d3dx8 implementing everything this
  # codebase actually calls (see that CMakeLists.txt), so drop min-dx8-sdk's
  # own d3dx8d from d3d8lib's INTERFACE_LINK_LIBRARIES rather than trying to
  # out-order or fight the third-party project's own configure logic.
  if(MINGW AND TARGET d3d8lib)
    get_target_property(_gx_d3d8lib_libs d3d8lib INTERFACE_LINK_LIBRARIES)
    if(_gx_d3d8lib_libs)
      list(REMOVE_ITEM _gx_d3d8lib_libs "d3dx8d")
      set_target_properties(d3d8lib PROPERTIES INTERFACE_LINK_LIBRARIES "${_gx_d3d8lib_libs}")
    endif()
    unset(_gx_d3d8lib_libs)
  endif()

elseif(APPLE AND SAGE_USE_MOLTENVK)
  # macOS: Build DXVK 2.6 from source using Meson + MoltenVK
  # GeneralsX @build BenderAI 24/02/2026 - Phase 5 macOS port (Session 61)
  find_program(MESON_EXECUTABLE meson HINTS /usr/local/bin /opt/homebrew/bin)
  find_program(NINJA_EXECUTABLE ninja HINTS /usr/local/bin /opt/homebrew/bin)

  if(NOT MESON_EXECUTABLE)
    message(FATAL_ERROR "DXVK macOS build requires meson: brew install meson")
  endif()
  if(NOT NINJA_EXECUTABLE)
    message(FATAL_ERROR "DXVK macOS build requires ninja: brew install ninja")
  endif()

  # Detect host architecture so Clang targets the correct slice.
  # IMPORTANT: prefer CMAKE_OSX_ARCHITECTURES (set by the preset) over uname -m.
  # On Apple Silicon Macs running CMake / meson via Rosetta, uname -m returns
  # x86_64 even though the native executable arch is arm64. Using CMAKE_OSX_ARCHITECTURES
  # (e.g. "arm64" from the macos-vulkan preset) avoids building an x86_64 dylib that
  # the arm64 game binary cannot dlopen.
  if(CMAKE_OSX_ARCHITECTURES)
    # Use the first entry (handles "arm64;x86_64" fat-binary requests too)
    list(GET CMAKE_OSX_ARCHITECTURES 0 DXVK_HOST_ARCH)
  else()
    execute_process(
      COMMAND uname -m
      OUTPUT_VARIABLE DXVK_HOST_ARCH
      OUTPUT_STRIP_TRAILING_WHITESPACE
    )
  endif()
  message(STATUS "Building DXVK ${DXVK_VERSION} for macOS/${DXVK_HOST_ARCH} with Meson (${MESON_EXECUTABLE})")

  include(ExternalProject)
  # GeneralsX @build BenderAI 13/03/2026 Add explicit source mode to keep remote branch updates deterministic by default.
  set(DXVK_LOCAL_FORK_DIR "${CMAKE_SOURCE_DIR}/references/fbraz3-dxvk")
  option(SAGE_DXVK_USE_LOCAL_FORK "Build DXVK from local references/fbraz3-dxvk checkout" OFF)

  if(SAGE_DXVK_USE_LOCAL_FORK AND EXISTS "${DXVK_LOCAL_FORK_DIR}/.git")
    set(DXVK_SOURCE_DIR "${DXVK_LOCAL_FORK_DIR}")
    message(STATUS "DXVK macOS build: using local fork source at ${DXVK_SOURCE_DIR}")
    # iOS needs Patches/dxvk-ios.patch (bundle-relative MoltenVK dlopen + SDL3
    # drawable fixes) — apply it idempotently: skip when the working tree
    # already carries it (reverse-check passes), fail the configure otherwise
    # so an unpatched DXVK can never ship silently.
    if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
      execute_process(
        COMMAND git -C "${DXVK_LOCAL_FORK_DIR}" apply --reverse --check "${CMAKE_SOURCE_DIR}/Patches/dxvk-ios.patch"
        RESULT_VARIABLE DXVK_PATCH_ALREADY_APPLIED
        ERROR_QUIET)
      if(NOT DXVK_PATCH_ALREADY_APPLIED EQUAL 0)
        execute_process(
          COMMAND git -C "${DXVK_LOCAL_FORK_DIR}" apply "${CMAKE_SOURCE_DIR}/Patches/dxvk-ios.patch"
          RESULT_VARIABLE DXVK_PATCH_RESULT)
        if(NOT DXVK_PATCH_RESULT EQUAL 0)
          message(FATAL_ERROR "Failed to apply Patches/dxvk-ios.patch to references/fbraz3-dxvk — the iOS DXVK build requires it.")
        endif()
        message(STATUS "DXVK iOS: applied Patches/dxvk-ios.patch")
      else()
        message(STATUS "DXVK iOS: Patches/dxvk-ios.patch already applied")
      endif()
    endif()
  elseif(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    # The remote clone has no way to receive the iOS patch; a silent fallback
    # here previously produced dylibs that die at Vulkan init on device.
    message(FATAL_ERROR "iOS DXVK requires the local fork submodule. Run: git submodule update --init references/fbraz3-dxvk")
  else()
    set(DXVK_SOURCE_DIR "${CMAKE_BINARY_DIR}/_deps/dxvk-src-fbraz3")
    message(STATUS "DXVK macOS build: using GitHub source clone at ${DXVK_SOURCE_DIR}")
  endif()
  set(DXVK_BUILD_DIR  "${CMAKE_BINARY_DIR}/_deps/dxvk-build-macos")
  set(DXVK_D3D8_LIB  "${DXVK_BUILD_DIR}/src/d3d8/libdxvk_d3d8.0.dylib")
  set(DXVK_D3D9_LIB  "${DXVK_BUILD_DIR}/src/d3d9/libdxvk_d3d9.0.dylib")

  # Detect Vulkan SDK location for Meson configuration.
  # VULKAN_SDK must point to the platform subdir (e.g. ~/VulkanSDK/1.4.x/macOS)
  # where lib/libvulkan.dylib and lib/libMoltenVK.dylib live.
  # GeneralsX @build BenderAI 03/03/2026: Normalize env path to macOS platform subdir
  set(VULKAN_SDK_ENV "$ENV{VULKAN_SDK}")

  # If VULKAN_SDK points to the version root (has macOS/ subdir), normalize it
  if(VULKAN_SDK_ENV AND EXISTS "${VULKAN_SDK_ENV}/macOS/lib/libMoltenVK.dylib")
    set(VULKAN_SDK_ENV "${VULKAN_SDK_ENV}/macOS")
    message(STATUS "DXVK macOS build: Normalized VULKAN_SDK to platform subdir: ${VULKAN_SDK_ENV}")
  endif()

  if(NOT VULKAN_SDK_ENV OR NOT EXISTS "${VULKAN_SDK_ENV}/lib/libMoltenVK.dylib")
    # Try home directory: look for ~/VulkanSDK/*/macOS
    file(GLOB VULKAN_HOME_DIRS "$ENV{HOME}/VulkanSDK/*/macOS")
    if(VULKAN_HOME_DIRS)
      list(SORT VULKAN_HOME_DIRS)
      list(REVERSE VULKAN_HOME_DIRS)
      list(GET VULKAN_HOME_DIRS 0 POTENTIAL_SDK)
      if(EXISTS "${POTENTIAL_SDK}/lib/libMoltenVK.dylib")
        set(VULKAN_SDK_ENV "${POTENTIAL_SDK}")
      endif()
    endif()
  endif()

  if(NOT VULKAN_SDK_ENV OR NOT EXISTS "${VULKAN_SDK_ENV}/lib/libMoltenVK.dylib")
    # Try common Homebrew locations
    foreach(BREW_PATH "/usr/local/Caskroom/vulkan-sdk/latest/VulkanSDK/macOS" "/opt/homebrew/Caskroom/vulkan-sdk/latest/VulkanSDK/macOS")
      if(EXISTS "${BREW_PATH}/lib/libMoltenVK.dylib")
        set(VULKAN_SDK_ENV "${BREW_PATH}")
        break()
      endif()
    endforeach()
  endif()

  if(VULKAN_SDK_ENV AND EXISTS "${VULKAN_SDK_ENV}/lib/libMoltenVK.dylib")
    message(STATUS "DXVK macOS build: Using Vulkan SDK at ${VULKAN_SDK_ENV}")
    set(VULKAN_SDK_ENV_VAR "VULKAN_SDK=${VULKAN_SDK_ENV}")
  else()
    message(WARNING "DXVK macOS build: Vulkan SDK / MoltenVK not found; Meson will search system paths")
    if(VULKAN_SDK_ENV)
      message(STATUS "  VULKAN_SDK checked: ${VULKAN_SDK_ENV}")
    endif()
    set(VULKAN_SDK_ENV_VAR "")
  endif()

  # iOS cross-compiles DXVK with a meson cross file (iPhoneOS sysroot); macOS uses
  # the native file. Arch/sysroot flags come from the machine file in both cases.
  if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    # The cross file is generated from a template so the iPhoneOS SDK path comes
    # from xcrun (Xcode-beta / renamed installs) instead of a hardcoded Xcode.app.
    execute_process(COMMAND xcrun --sdk iphoneos --show-sdk-path
                    OUTPUT_VARIABLE IOS_SDK OUTPUT_STRIP_TRAILING_WHITESPACE
                    COMMAND_ERROR_IS_FATAL ANY)
    configure_file(${CMAKE_SOURCE_DIR}/cmake/meson-arm64-ios-cross.ini.in
                   ${CMAKE_BINARY_DIR}/meson-arm64-ios-cross.ini @ONLY)
    set(DXVK_MESON_MACHINE_ARGS --cross-file ${CMAKE_BINARY_DIR}/meson-arm64-ios-cross.ini)
  else()
    set(DXVK_MESON_MACHINE_ARGS --native-file ${CMAKE_SOURCE_DIR}/cmake/meson-arm64-native.ini)
  endif()

  # Generate a pkg-config file for the in-tree (FetchContent) SDL3 so meson's
  # dependency('SDL3') resolves to it. Without this, meson silently falls back to a
  # system SDL2 (e.g. Homebrew) and compiles the WSI as Sdl2WsiDriver, which cannot
  # drive the SDL3 window the game creates (D3D device creation then fails at runtime).
  set(DXVK_SDL3_PC_DIR "${CMAKE_BINARY_DIR}/sdl3-pkgconfig")
  file(WRITE "${DXVK_SDL3_PC_DIR}/sdl3.pc"
"prefix=${CMAKE_BINARY_DIR}/_deps
libdir=\${prefix}/sdl3-build
includedir=\${prefix}/sdl3-src/include

Name: sdl3
Description: Simple DirectMedia Layer (in-tree FetchContent build)
Version: 3.4.2
Libs: -L\${libdir} -lSDL3
Cflags: -I\${includedir}
")
  if(DEFINED ENV{PKG_CONFIG_PATH})
    set(DXVK_PKG_CONFIG_PATH "${DXVK_SDL3_PC_DIR}:$ENV{PKG_CONFIG_PATH}")
  else()
    set(DXVK_PKG_CONFIG_PATH "${DXVK_SDL3_PC_DIR}")
  endif()
  set(DXVK_PKG_CONFIG_ENV "PKG_CONFIG_PATH=${DXVK_PKG_CONFIG_PATH}")

  if(SAGE_DXVK_USE_LOCAL_FORK AND EXISTS "${DXVK_LOCAL_FORK_DIR}/.git")
    ExternalProject_Add(dxvk_macos_build
      # GeneralsX @build BenderAI 13/03/2026 Build from local fbraz3 fork to avoid stale remote hash pins.
      SOURCE_DIR        ${DXVK_SOURCE_DIR}
      BINARY_DIR        ${DXVK_BUILD_DIR}
      DOWNLOAD_COMMAND  ""
      UPDATE_COMMAND    ""
      PATCH_COMMAND     ""
      CONFIGURE_COMMAND ${CMAKE_COMMAND} -E env CC=clang CXX=clang++ "CFLAGS=-arch ${DXVK_HOST_ARCH} -mcpu=apple-m1" "CXXFLAGS=-arch ${DXVK_HOST_ARCH} -mcpu=apple-m1" "LDFLAGS=-arch ${DXVK_HOST_ARCH}" "${DXVK_PKG_CONFIG_ENV}" ${VULKAN_SDK_ENV_VAR} ${MESON_EXECUTABLE} setup ${DXVK_BUILD_DIR} ${DXVK_SOURCE_DIR} ${DXVK_MESON_MACHINE_ARGS} -Dnative_sdl3=enabled -Dnative_sdl2=disabled -Dnative_glfw=disabled --buildtype=release --reconfigure
      BUILD_COMMAND     ${NINJA_EXECUTABLE} -C ${DXVK_BUILD_DIR} src/d3d9/libdxvk_d3d9.0.dylib src/d3d8/libdxvk_d3d8.0.dylib
      INSTALL_COMMAND   ""
      UPDATE_DISCONNECTED TRUE
    )
  else()
    # GeneralsX @build copilot 01/04/2026 Pin remote DXVK to immutable commit produced by fix/macos-size_t-cstddef.
    set(DXVK_REMOTE_REF 46a3bc018bcae408d49d3c500e4e536a11f6789a)
    ExternalProject_Add(dxvk_macos_build
      # GeneralsX @build BenderAI 08/04/2026 Consume pre-patched source from pinned fork commit.
      GIT_REPOSITORY    https://github.com/fbraz3/dxvk.git
      GIT_TAG           ${DXVK_REMOTE_REF}
      # GeneralsX @build copilot 01/04/2026 Keep pinned commit fetch reliable across clean CI builds.
      GIT_SHALLOW       FALSE
      SOURCE_DIR        ${DXVK_SOURCE_DIR}
      BINARY_DIR        ${DXVK_BUILD_DIR}
      PATCH_COMMAND     ""
      CONFIGURE_COMMAND ${CMAKE_COMMAND} -E env CC=clang CXX=clang++ "CFLAGS=-arch ${DXVK_HOST_ARCH} -mcpu=apple-m1" "CXXFLAGS=-arch ${DXVK_HOST_ARCH} -mcpu=apple-m1" "LDFLAGS=-arch ${DXVK_HOST_ARCH}" "${DXVK_PKG_CONFIG_ENV}" ${VULKAN_SDK_ENV_VAR} ${MESON_EXECUTABLE} setup ${DXVK_BUILD_DIR} ${DXVK_SOURCE_DIR} ${DXVK_MESON_MACHINE_ARGS} -Dnative_sdl3=enabled -Dnative_sdl2=disabled -Dnative_glfw=disabled --buildtype=release --reconfigure
      BUILD_COMMAND     ${NINJA_EXECUTABLE} -C ${DXVK_BUILD_DIR} src/d3d9/libdxvk_d3d9.0.dylib src/d3d8/libdxvk_d3d8.0.dylib
      INSTALL_COMMAND   ""
      UPDATE_DISCONNECTED FALSE
    )
  endif()

  # Copy libdxvk_d3d9 + libdxvk_d3d8 to build dir and create unversioned symlinks.
  # d3d8 links against d3d9 via @rpath, so both must be present at runtime.
  add_custom_command(
    OUTPUT  "${CMAKE_BINARY_DIR}/libdxvk_d3d9.0.dylib"
            "${CMAKE_BINARY_DIR}/libdxvk_d3d8.0.dylib"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
              ${DXVK_D3D9_LIB} "${CMAKE_BINARY_DIR}/libdxvk_d3d9.0.dylib"
    COMMAND ${CMAKE_COMMAND} -E create_symlink
              libdxvk_d3d9.0.dylib "${CMAKE_BINARY_DIR}/libdxvk_d3d9.dylib"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
              ${DXVK_D3D8_LIB} "${CMAKE_BINARY_DIR}/libdxvk_d3d8.0.dylib"
    COMMAND ${CMAKE_COMMAND} -E create_symlink
              libdxvk_d3d8.0.dylib "${CMAKE_BINARY_DIR}/libdxvk_d3d8.dylib"
    DEPENDS dxvk_macos_build
    COMMENT "Installing libdxvk_d3d8 + libdxvk_d3d9 to build directory"
  )
  add_custom_target(dxvk_d3d8_install ALL
    DEPENDS "${CMAKE_BINARY_DIR}/libdxvk_d3d8.0.dylib"
            "${CMAKE_BINARY_DIR}/libdxvk_d3d9.0.dylib"
  )

  # Export path so other cmake files know where the headers are
  set(DXVK_INCLUDE_DIR "${DXVK_SOURCE_DIR}/include/native" CACHE PATH "DXVK native headers")
  # GeneralsX @build felipebraz 10/06/2025 Mirror lowercase dxvk_SOURCE_DIR that FetchContent sets on Linux
  # so CompatLib/CMakeLists.txt check works on macOS as well (CACHE PATH survives auto-regeneration)
  set(dxvk_SOURCE_DIR "${DXVK_SOURCE_DIR}" CACHE PATH "DXVK source directory (macOS)")
  message(STATUS "DXVK source directory: ${DXVK_SOURCE_DIR}")
  message(STATUS "DXVK d3d8 library:     ${DXVK_D3D8_LIB}")

elseif(ANDROID)
  # Android: Build DXVK 2.7.1 from source using Meson + the NDK clang cross toolchain.
  # GeneralsX @build Android port 06/07/2026
  # Unlike iOS there is no MoltenVK layer: Android speaks Vulkan natively, so the
  # chain is D3D8 -> DXVK -> Vulkan -> the Q92 Turnip shim -> Mesa Turnip.
  # The Android patch selects libvulkad.so after the launcher preflights its
  # linker namespace and HAL interposer.
  find_program(MESON_EXECUTABLE meson)
  find_program(NINJA_EXECUTABLE ninja)

  if(NOT MESON_EXECUTABLE)
    message(FATAL_ERROR "DXVK Android build requires meson (pip install meson / brew install meson / apt install meson)")
  endif()
  if(NOT NINJA_EXECUTABLE)
    message(FATAL_ERROR "DXVK Android build requires ninja")
  endif()

  include(ExternalProject)
  set(DXVK_LOCAL_FORK_DIR "${CMAKE_SOURCE_DIR}/references/fbraz3-dxvk")
  option(SAGE_DXVK_USE_LOCAL_FORK "Build DXVK from local references/fbraz3-dxvk checkout" OFF)

  if(NOT (SAGE_DXVK_USE_LOCAL_FORK AND EXISTS "${DXVK_LOCAL_FORK_DIR}/.git"))
    # Android needs local patches (unversioned .so naming for APK packaging);
    # a remote clone cannot receive them, and a silent fallback would produce
    # libraries the app's linker namespace can never resolve.
    message(FATAL_ERROR "Android DXVK requires the local fork submodule. Run: git submodule update --init references/fbraz3-dxvk")
  endif()
  set(DXVK_SOURCE_DIR "${DXVK_LOCAL_FORK_DIR}")
  set(DXVK_EXPECTED_SOURCE_COMMIT "6f3a758f7982fc51a5ddd41f316aef13c6dd1285")
  execute_process(
    COMMAND git -C "${DXVK_SOURCE_DIR}" rev-parse HEAD
    OUTPUT_VARIABLE DXVK_ACTUAL_SOURCE_COMMIT
    OUTPUT_STRIP_TRAILING_WHITESPACE
    RESULT_VARIABLE DXVK_GIT_RESULT)
  if(NOT DXVK_GIT_RESULT EQUAL 0)
    message(FATAL_ERROR "Unable to read the DXVK submodule HEAD at ${DXVK_SOURCE_DIR}.")
  endif()
  if(NOT DXVK_ACTUAL_SOURCE_COMMIT STREQUAL DXVK_EXPECTED_SOURCE_COMMIT)
    message(FATAL_ERROR
      "Android DXVK source mismatch: expected ${DXVK_EXPECTED_SOURCE_COMMIT}, got ${DXVK_ACTUAL_SOURCE_COMMIT}. "
      "Update the references/fbraz3-dxvk gitlink deliberately before building.")
  endif()
  message(STATUS "DXVK Android build: verified source commit ${DXVK_ACTUAL_SOURCE_COMMIT}")

  # DXVK's direct SPIRV-Headers submodule and dxbc-spirv's own nested
  # SPIRV-Headers submodule are both required. The latter is included by
  # subprojects/dxbc-spirv/spirv/spirv_types.h using a relative source path.
  # Check both locations so an incomplete non-recursive checkout fails here,
  # before Meson starts compiling hundreds of objects.
  if(NOT EXISTS "${DXVK_LOCAL_FORK_DIR}/include/spirv/include/spirv/unified1/spirv.hpp"
      OR NOT EXISTS "${DXVK_LOCAL_FORK_DIR}/subprojects/dxbc-spirv/submodules/spirv_headers/include/spirv/unified1/spirv.hpp")
    message(FATAL_ERROR "DXVK Android build: required SPIR-V submodules missing. Run: git -C ${DXVK_LOCAL_FORK_DIR} submodule update --init --recursive --depth 1")
  endif()

  # glslangValidator compiles DXVK's GLSL blit/present shaders to SPIR-V at
  # build time (host tool; apt install glslang-tools / brew install glslang).
  find_program(GLSLANG_EXECUTABLE NAMES glslangValidator glslang)
  if(NOT GLSLANG_EXECUTABLE)
    message(FATAL_ERROR "DXVK Android build requires glslangValidator (apt install glslang-tools / brew install glslang)")
  endif()

  # DXVK 2.7.1 uses a deliberately rebased Android patch set.
  # Do not apply the legacy 2.6-era patch list wholesale: the relevant ARM
  # refcount, resource-pool, sparse, and presenter fixes are ported separately
  # below. Mali-only workarounds are intentionally excluded for Adreno 620.
  set(DXVK_PATCH_NAMES
    dxvk-2.7.1-android.patch
    dxvk-2.7.1-android-presenter.patch
    dxvk-2.7.1-arm-refcount-order.patch
    dxvk-2.7.1-resource-pool-locking.patch
    dxvk-2.7.1-sparse-null-page.patch
  )

  foreach(DXVK_PATCH_NAME ${DXVK_PATCH_NAMES})
    set(DXVK_PATCH_FILE "${CMAKE_SOURCE_DIR}/Patches/${DXVK_PATCH_NAME}")
    if(NOT EXISTS "${DXVK_PATCH_FILE}")
      message(FATAL_ERROR "Required DXVK patch is missing: ${DXVK_PATCH_FILE}")
    endif()

    execute_process(
      COMMAND git -C "${DXVK_LOCAL_FORK_DIR}" apply --recount --ignore-whitespace --reverse --check "${DXVK_PATCH_FILE}"
      RESULT_VARIABLE DXVK_PATCH_ALREADY_APPLIED
      ERROR_QUIET)
    if(NOT DXVK_PATCH_ALREADY_APPLIED EQUAL 0)
      execute_process(
        COMMAND git -C "${DXVK_LOCAL_FORK_DIR}" apply --recount --ignore-whitespace "${DXVK_PATCH_FILE}"
        RESULT_VARIABLE DXVK_PATCH_RESULT)
      if(NOT DXVK_PATCH_RESULT EQUAL 0)
        message(FATAL_ERROR "Failed to apply ${DXVK_PATCH_FILE} to DXVK 2.7.1.")
      endif()
      message(STATUS "DXVK Android: applied ${DXVK_PATCH_NAME}")
    else()
      message(STATUS "DXVK Android: ${DXVK_PATCH_NAME} already applied")
    endif()
  endforeach()

  set(DXVK_BUILD_DIR "${CMAKE_BINARY_DIR}/_deps/dxvk-build-android")
  set(DXVK_D3D8_LIB  "${DXVK_BUILD_DIR}/src/d3d8/libdxvk_d3d8.so")
  set(DXVK_D3D9_LIB  "${DXVK_BUILD_DIR}/src/d3d9/libdxvk_d3d9.so")

  # Locate the NDK's llvm toolchain bin dir for the meson cross file. The NDK
  # toolchain file (chainloaded by vcpkg) sets CMAKE_ANDROID_NDK / ANDROID_NDK.
  if(CMAKE_ANDROID_NDK)
    set(DXVK_ANDROID_NDK "${CMAKE_ANDROID_NDK}")
  elseif(ANDROID_NDK)
    set(DXVK_ANDROID_NDK "${ANDROID_NDK}")
  elseif(DEFINED ENV{ANDROID_NDK_HOME})
    set(DXVK_ANDROID_NDK "$ENV{ANDROID_NDK_HOME}")
  else()
    message(FATAL_ERROR "DXVK Android build: cannot locate the NDK (CMAKE_ANDROID_NDK/ANDROID_NDK/ANDROID_NDK_HOME all unset)")
  endif()
  file(GLOB DXVK_NDK_TOOLCHAIN_BINS "${DXVK_ANDROID_NDK}/toolchains/llvm/prebuilt/*/bin")
  if(NOT DXVK_NDK_TOOLCHAIN_BINS)
    message(FATAL_ERROR "DXVK Android build: no llvm toolchain found under ${DXVK_ANDROID_NDK}/toolchains/llvm/prebuilt")
  endif()
  list(GET DXVK_NDK_TOOLCHAIN_BINS 0 ANDROID_TOOLCHAIN_BIN)

  # API level, in order of trustworthiness. GeneralsX @bugfix Android CI
  # 07/07/2026: when vcpkg chainloads the NDK toolchain, CMAKE_SYSTEM_VERSION
  # can end up as the literal "1" (vcpkg's generic Android system stanza) —
  # which produced a nonexistent aarch64-linux-android1-clang in the cross
  # file. Prefer the NDK toolchain's own numeric ANDROID_PLATFORM_LEVEL, then
  # the ANDROID_PLATFORM cache var ("android-28") the preset sets, and only
  # then a sanity-checked CMAKE_SYSTEM_VERSION (real API levels start at 21
  # for arm64).
  if(ANDROID_PLATFORM_LEVEL MATCHES "^[0-9]+$")
    set(ANDROID_API "${ANDROID_PLATFORM_LEVEL}")
  elseif(ANDROID_PLATFORM MATCHES "([0-9]+)$")
    set(ANDROID_API "${CMAKE_MATCH_1}")
  elseif(CMAKE_SYSTEM_VERSION MATCHES "^[0-9]+$" AND CMAKE_SYSTEM_VERSION GREATER_EQUAL 21)
    set(ANDROID_API "${CMAKE_SYSTEM_VERSION}")
  else()
    set(ANDROID_API "28")
  endif()
  message(STATUS "Building DXVK ${DXVK_VERSION} for Android arm64-v8a (API ${ANDROID_API}) with Meson (${MESON_EXECUTABLE})")

  # Generate a pkg-config file for the in-tree (FetchContent) SDL3 so meson's
  # dependency('SDL3') resolves to it — the exact same silent-SDL2-fallback trap
  # as on macOS applies (see above). DXVK_SDL3_PC_DIR must be set BEFORE the
  # cross file is configured below: the template embeds it as the host
  # machine's pkg_config_libdir (env vars only reach the build machine in a
  # meson cross build).
  set(DXVK_SDL3_PC_DIR "${CMAKE_BINARY_DIR}/sdl3-pkgconfig")
  # The file is written under BOTH casings: meson asks pkg-config for 'SDL3',
  # and pkg-config maps that to SDL3.pc on a case-sensitive filesystem — a
  # lowercase-only sdl3.pc worked on macOS (case-insensitive) and silently
  # broke the SDL3 lookup on Linux.
  foreach(DXVK_SDL3_PC_NAME sdl3.pc SDL3.pc)
    file(WRITE "${DXVK_SDL3_PC_DIR}/${DXVK_SDL3_PC_NAME}"
"prefix=${CMAKE_BINARY_DIR}/_deps
libdir=\${prefix}/sdl3-build
includedir=\${prefix}/sdl3-src/include

Name: sdl3
Description: Simple DirectMedia Layer (in-tree FetchContent build)
Version: 3.4.2
Libs: -L\${libdir} -lSDL3
Cflags: -I\${includedir}
")
  endforeach()
  # Belt-and-braces for the build machine side; the host machine reads the
  # pkg_config_libdir property from the cross file.
  set(DXVK_PKG_CONFIG_ENV "PKG_CONFIG_LIBDIR=${DXVK_SDL3_PC_DIR}")

  configure_file(${CMAKE_SOURCE_DIR}/cmake/meson-arm64-android-cross.ini.in
                 ${CMAKE_BINARY_DIR}/meson-arm64-android-cross.ini @ONLY)
  set(DXVK_MESON_MACHINE_ARGS --cross-file ${CMAKE_BINARY_DIR}/meson-arm64-android-cross.ini)

  ExternalProject_Add(dxvk_android_build
    SOURCE_DIR        ${DXVK_SOURCE_DIR}
    BINARY_DIR        ${DXVK_BUILD_DIR}
    DOWNLOAD_COMMAND  ""
    UPDATE_COMMAND    ""
    PATCH_COMMAND     ""
    CONFIGURE_COMMAND ${CMAKE_COMMAND} -E env "${DXVK_PKG_CONFIG_ENV}" ${MESON_EXECUTABLE} setup ${DXVK_BUILD_DIR} ${DXVK_SOURCE_DIR} ${DXVK_MESON_MACHINE_ARGS} -Dnative_sdl3=enabled -Dnative_sdl2=disabled -Dnative_glfw=disabled --buildtype=release --reconfigure
    BUILD_COMMAND     ${NINJA_EXECUTABLE} -C ${DXVK_BUILD_DIR} src/d3d9/libdxvk_d3d9.so src/d3d8/libdxvk_d3d8.so
    BUILD_BYPRODUCTS  ${DXVK_D3D9_LIB} ${DXVK_D3D8_LIB}
    INSTALL_COMMAND   ""
    UPDATE_DISCONNECTED TRUE
    BUILD_ALWAYS      TRUE
  )
  # GeneralsX @bugfix Android port 30/07/2026 Two compounding staleness bugs
  # found the hard way -- libdxvk_d3d9.so in this environment was last
  # actually built 23/07, and every DXVK source patch applied since
  # (including two meant to fix real device crashes, today) silently never
  # made it into a single shipped APK despite every build reporting success:
  #   1. Without BUILD_ALWAYS, ExternalProject_Add only ever runs
  #      BUILD_COMMAND once and then trusts a stamp file forever, regardless
  #      of source changes. Ninja's own incremental build inside
  #      DXVK_BUILD_DIR is a no-op in well under a second when nothing
  #      changed, so forcing this step to always run costs nothing and makes
  #      ninja -- not a CMake stamp file -- the actual source of truth.
  #   2. Even with (1) fixed, the add_custom_command below that copies the
  #      built .so out of DXVK_BUILD_DIR only depended on the
  #      dxvk_android_build *target* (an ordering-only dependency), not on
  #      the .so *file* -- so Ninja never saw a reason to re-run the copy
  #      when the file's content changed underneath it, and kept shipping
  #      the stale copy. BUILD_BYPRODUCTS is what tells Ninja these paths
  #      are real files this target produces, so downstream DEPENDS on the
  #      file (not just the target) actually tracks freshness.
  # meson links the DXVK libs against the in-tree libSDL3.so (from the generated
  # sdl3.pc); make sure it exists before the ExternalProject's build step runs.
  if(TARGET SDL3-shared)
    add_dependencies(dxvk_android_build SDL3-shared)
  endif()

  # Copy libdxvk_d3d8 + libdxvk_d3d9 to the build dir root, where the packaging
  # script picks them up as jniLibs. d3d8 links d3d9 via DT_NEEDED, both ship.
  # The 2.7.1 Android patch removes Meson's version suffix at link time, so
  # both the actual filenames and DT_SONAME values are unversioned. Do not
  # rename a versioned library here: its embedded SONAME would still be wrong.
  add_custom_command(
    OUTPUT  "${CMAKE_BINARY_DIR}/libdxvk_d3d9.so"
            "${CMAKE_BINARY_DIR}/libdxvk_d3d8.so"
    COMMAND ${CMAKE_COMMAND} -E make_directory "${CMAKE_BINARY_DIR}"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
              ${DXVK_D3D9_LIB} "${CMAKE_BINARY_DIR}/libdxvk_d3d9.so"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
              ${DXVK_D3D8_LIB} "${CMAKE_BINARY_DIR}/libdxvk_d3d8.so"
    DEPENDS dxvk_android_build ${DXVK_D3D9_LIB} ${DXVK_D3D8_LIB}
    COMMENT "Installing libdxvk_d3d8 + libdxvk_d3d9 to build directory (unversioned for Android)"
  )
  add_custom_target(dxvk_d3d8_install ALL
    DEPENDS "${CMAKE_BINARY_DIR}/libdxvk_d3d8.so"
            "${CMAKE_BINARY_DIR}/libdxvk_d3d9.so"
  )

  # Export paths so other cmake files know where the headers are
  set(DXVK_INCLUDE_DIR "${DXVK_SOURCE_DIR}/include/native" CACHE PATH "DXVK native headers")
  set(dxvk_SOURCE_DIR "${DXVK_SOURCE_DIR}" CACHE PATH "DXVK source directory (Android)")
  message(STATUS "DXVK source directory: ${DXVK_SOURCE_DIR}")
  message(STATUS "DXVK d3d8 library:     ${DXVK_D3D8_LIB}")

else()
  # Linux: Fetch pre-built DXVK native binary for DirectX→Vulkan translation
  # Native 32-bit and 64-bit Linux binaries (.so)
  FetchContent_Declare(
    dxvk
    URL        https://github.com/doitsujin/dxvk/releases/download/v2.6/dxvk-native-2.6-steamrt-sniper.tar.gz
  )
  FetchContent_MakeAvailable(dxvk)
  message(STATUS "Using DXVK native (Linux DirectX→Vulkan)")
  message(STATUS "DXVK source directory: ${dxvk_SOURCE_DIR}")
endif()
