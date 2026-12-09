#!/bin/bash
# Build Zero Hour for Android (arm64-v8a): checks deps, configures the
# android-vulkan preset, builds the game (libmain.so), Turnip shim, and the pinned
# DXVK 2.7.1 D3D8/D3D9 runtime from source, then verifies Android ELF architecture,
# unversioned APK SONAMEs, SDL3 linkage, and required exports.
#
# Prerequisites:
#   - Android NDK r26+          export ANDROID_NDK_HOME=~/Android/Sdk/ndk/<ver>
#   - vcpkg (FULL clone)        export VCPKG_ROOT=~/vcpkg
#   - cmake >= 3.25, ninja, meson, pkg-config, git
#   - git submodule update --init references/fbraz3-dxvk
#
# Usage: ./scripts/build/android/build-android-zh.sh [--configure-only]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
BUILD_DIR="${PROJECT_ROOT}/build/android-vulkan"

CONFIGURE_ONLY=0
for arg in "$@"; do
    case "$arg" in
        --configure-only) CONFIGURE_ONLY=1 ;;
        *) echo "ERROR: unknown argument '$arg' (usage: $0 [--configure-only])"; exit 1 ;;
    esac
done

# --- dependency checks -------------------------------------------------------
fail=0
if [[ -z "${ANDROID_NDK_HOME:-}" || ! -d "${ANDROID_NDK_HOME}" ]]; then
    echo "ERROR: ANDROID_NDK_HOME is unset or not a directory."
    echo "       Install the NDK (Android Studio SDK Manager or dl.google.com/android/repository)"
    echo "       and: export ANDROID_NDK_HOME=<sdk>/ndk/<version>"
    fail=1
elif [[ ! -f "${ANDROID_NDK_HOME}/build/cmake/android.toolchain.cmake" ]]; then
    echo "ERROR: ${ANDROID_NDK_HOME} does not look like an NDK (no build/cmake/android.toolchain.cmake)"
    fail=1
fi
if [[ -z "${VCPKG_ROOT:-}" || ! -f "${VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake" ]]; then
    echo "ERROR: VCPKG_ROOT is unset or has no scripts/buildsystems/vcpkg.cmake."
    echo "       git clone https://github.com/microsoft/vcpkg ~/vcpkg && ~/vcpkg/bootstrap-vcpkg.sh"
    echo "       (FULL clone — a shallow clone breaks manifest baselines)"
    fail=1
fi
for tool in cmake ninja meson pkg-config git; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "ERROR: '$tool' not found on PATH"
        fail=1
    fi
done
if ! command -v glslangValidator >/dev/null 2>&1 && ! command -v glslang >/dev/null 2>&1; then
    echo "ERROR: glslangValidator not found (DXVK compiles its GLSL shaders with it)."
    echo "       apt install glslang-tools / brew install glslang"
    fail=1
fi
if [[ ! -e "${PROJECT_ROOT}/references/fbraz3-dxvk/.git" ]]; then
    echo "ERROR: DXVK fork submodule missing. Run:"
    echo "       git -C ${PROJECT_ROOT} submodule update --init references/fbraz3-dxvk"
    fail=1
elif [[ ! -f "${PROJECT_ROOT}/references/fbraz3-dxvk/include/spirv/include/spirv/unified1/spirv.hpp" ]]; then
    echo "ERROR: DXVK's nested submodules missing (SPIRV-Headers/Vulkan-Headers). Run:"
    echo "       git -C ${PROJECT_ROOT}/references/fbraz3-dxvk submodule update --init --depth 1"
    fail=1
fi
[[ $fail -eq 0 ]] || exit 1

# --- configure + build -------------------------------------------------------
cd "${PROJECT_ROOT}"
echo "==> Configuring (preset: android-vulkan)"
cmake --preset android-vulkan

if [[ $CONFIGURE_ONLY -eq 1 ]]; then
    echo "==> Configure-only requested; stopping."
    exit 0
fi

echo "==> Building z_generals (libmain.so) + Turnip Vulkan shim"
# The NetherSX2-derived namespace loader is runtime-loaded by SDL3.
# Build its three shared libraries explicitly in this targeted local workflow.
# GeneralsX @build Android port 08/09/2026 Force the crash handler to recompile every
# build, so the "[build compiled ...]" stamp it prints is the stamp of THIS build.
# It bakes in __DATE__/__TIME__, and nothing normally edits that file, so an
# incremental build left the stamp frozen at whenever it was last touched -- which
# made every device log claim the same build date regardless of what was actually
# installed. Several rounds of a bug hunt were spent unable to tell one build from
# another because of it. One touch is cheaper than that ambiguity.
touch "${PROJECT_ROOT}/GeneralsMD/Code/Main/AndroidCrashHandler.cpp"

cmake --build "${BUILD_DIR}" --target z_generals q92_turnip_vulkan_shim dxvk_d3d8_install

# DXVK is built from the pinned local submodule and copied into BUILD_DIR by
# cmake/dx8.cmake. Never replace these outputs with a donor APK's libraries.

# --- artifact verification ---------------------------------------------------
# Silent fallbacks all exit 0; check what actually got built.
READELF="$(ls "${ANDROID_NDK_HOME}"/toolchains/llvm/prebuilt/*/bin/llvm-readelf 2>/dev/null | head -1)"
[[ -n "${READELF}" ]] || READELF="readelf"

GAME_LIB="$(find "${BUILD_DIR}" -name libmain.so -not -path "*/_deps/*" | head -1)"
if [[ -z "${GAME_LIB}" ]]; then
    echo "ERROR: libmain.so not found under ${BUILD_DIR}"
    exit 1
fi
# NOTE: capture first, then grep. Under `set -o pipefail`, `readelf | grep -q`
# reports the pipeline as failed whenever grep exits on its first match before
# readelf has finished writing, killing readelf with SIGPIPE (status 141) -- a
# race that fails a perfectly good AArch64 build at random.
GAME_LIB_ELF_HEADER="$("${READELF}" -h "${GAME_LIB}")"
if ! grep -q "AArch64" <<< "${GAME_LIB_ELF_HEADER}"; then
    echo "ERROR: ${GAME_LIB} is not AArch64 — wrong toolchain reached the build."
    exit 1
fi

for lib in libdxvk_d3d8.so libdxvk_d3d9.so; do
    if [[ ! -f "${BUILD_DIR}/${lib}" ]]; then
        echo "ERROR: ${BUILD_DIR}/${lib} missing — DXVK build failed upstream of packaging."
        exit 1
    fi
done
for lib in libvulkad.so libhook_impl.so libmain_hook.so; do
    if [[ ! -f "${BUILD_DIR}/turnip-shim/${lib}" ]]; then
        echo "ERROR: ${BUILD_DIR}/turnip-shim/${lib} missing — namespace shim build failed."
        exit 1
    fi
done
for lib in libdxvk_d3d8.so libdxvk_d3d9.so; do
    HEADER="$("${READELF}" -h "${BUILD_DIR}/${lib}")"
    grep -q "AArch64" <<< "${HEADER}" || {
        echo "ERROR: ${lib} is not an AArch64 Android ELF."
        exit 1
    }
done
D3D8_DYNAMIC="$("${READELF}" -d "${BUILD_DIR}/libdxvk_d3d8.so")"
D3D9_DYNAMIC="$("${READELF}" -d "${BUILD_DIR}/libdxvk_d3d9.so")"
grep -Fq "Library soname: [libdxvk_d3d8.so]" <<< "${D3D8_DYNAMIC}" || {
    echo "ERROR: D3D8 SONAME is not the unversioned APK filename."
    exit 1
}
grep -Fq "Library soname: [libdxvk_d3d9.so]" <<< "${D3D9_DYNAMIC}" || {
    echo "ERROR: D3D9 SONAME is not the unversioned APK filename."
    exit 1
}
SDL3_LIB="${BUILD_DIR}/_deps/sdl3-build/libSDL3.so"
if [[ ! -s "${SDL3_LIB}" ]]; then
    echo "ERROR: packaged SDL3 runtime is missing: ${SDL3_LIB}"
    exit 1
fi
DXVK_D3D9_STRINGS="$(strings "${BUILD_DIR}/libdxvk_d3d9.so" || true)"
grep -Fq "libSDL3.so" <<< "${DXVK_D3D9_STRINGS}" || {
    echo "ERROR: DXVK D3D9 does not contain the Android SDL3 runtime soname."
    exit 1
}
grep -Fq "libvulkad.so" <<< "${DXVK_D3D9_STRINGS}" || {
    echo "ERROR: DXVK D3D9 does not select the preflighted Turnip shim."
    exit 1
}
D3D8_SYMBOLS="$("${READELF}" --dyn-syms -W "${BUILD_DIR}/libdxvk_d3d8.so")"
grep -Fq "Direct3DCreate8" <<< "${D3D8_SYMBOLS}" || {
    echo "ERROR: D3D8 bridge does not export Direct3DCreate8."
    exit 1
}
D3D9_SYMBOLS="$("${READELF}" --dyn-syms -W "${BUILD_DIR}/libdxvk_d3d9.so")"
grep -Fq "Direct3DCreate9" <<< "${D3D9_SYMBOLS}" || {
    echo "ERROR: DXVK Native runtime does not export Direct3DCreate9."
    exit 1
}
D3D8_NEEDED="$("${READELF}" -d "${BUILD_DIR}/libdxvk_d3d8.so")"
grep -Fq "libdxvk_d3d9.so" <<< "${D3D8_NEEDED}" || {
    echo "ERROR: D3D8 bridge is not linked to the packaged DXVK D3D9 soname."
    exit 1
}

echo "==> OK"
echo "    game:  ${GAME_LIB}"
echo "    dxvk:  DXVK 2.7.1 source build + Android SONAME/SDL3/Turnip checks passed"
echo "Next: ./scripts/build/android/package-android-zh.sh"
