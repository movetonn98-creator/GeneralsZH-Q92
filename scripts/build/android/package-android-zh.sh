#!/bin/bash
# Package the Android build of Zero Hour into an APK.
#
# Flow:
#   1. Stage the native libraries built by build-android-zh.sh into the Gradle
#      shell's jniLibs (libmain.so, SDL3, SDL3_image, openal, gamespy, DXVK
#      d3d8/d3d9, libc++_shared from the NDK).
#   2. Stage SDL3's Java glue (org.libsdl.app.SDLActivity et al) from the
#      in-tree SDL3 source, so Java and native SDL always match versions.
#   3. Stage small runtime assets bundled into the APK and extracted on first
#      launch: fonts/ (Liberation, renamed), dxvk.conf, DefaultOptions.ini.
#   4. gradle assembleDebug -> app-debug.apk, ready for adb install.
#
# Game .big archives are NOT packaged: the user copies their own game data to
# /storage/emulated/0/Android/data/com.generalsx.zerohour/files/ (see
# docs/port/ANDROID_PORT.md).
#
# Usage: ./scripts/build/android/package-android-zh.sh [--install]
#   --install  adb install the APK to the first connected device
set -euo pipefail

DO_INSTALL=0
for arg in "$@"; do
    case "$arg" in
        --install) DO_INSTALL=1 ;;
        *) echo "ERROR: unknown argument '$arg' (usage: $0 [--install])"; exit 1 ;;
    esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
BUILD_DIR="${PROJECT_ROOT}/build/android-vulkan"
ANDROID_DIR="${PROJECT_ROOT}/android"
JNILIBS="${ANDROID_DIR}/app/src/main/jniLibs/arm64-v8a"
JAVA_SDL="${ANDROID_DIR}/app/src/main/java-sdl"
ASSETS="${ANDROID_DIR}/app/src/main/assets/gamedata"
DEFAULT_DRIVER_ASSETS="${ANDROID_DIR}/app/src/main/assets/default_driver"
STAGING="${GX_ANDROID_STAGING:-${HOME}/GeneralsX/android-staging}"
EXPECTED_TURNIP_VERSION="v26.0.0-rc08"

if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
    echo "ERROR: ANDROID_NDK_HOME must be set (for NDK tools and libc++_shared.so)."
    exit 1
fi
READELF=""
for candidate in "${ANDROID_NDK_HOME}"/toolchains/llvm/prebuilt/*/bin/llvm-readelf; do
    if [[ -x "${candidate}" ]]; then
        READELF="${candidate}"
        break
    fi
done
if [[ -z "${READELF}" || ! -x "${READELF}" ]]; then
    echo "ERROR: NDK llvm-readelf not found under ${ANDROID_NDK_HOME}"
    exit 1
fi

# --- 0. stage and validate the Turnip namespace HAL ----------------------
# --- 1. native libraries -----------------------------------------------------

# Mesa's Android build (android-stub=true) exports HMI and is itself the HAL.
# No synthetic HAL wrapper or ICD GIPA shim is built.
if [[ ! -f "${STAGING}/default_driver/meta.json" \
      || ! -f "${STAGING}/default_driver/turnip-version.txt" \
      || "$(cat "${STAGING}/default_driver/turnip-version.txt" 2>/dev/null || true)" != "${EXPECTED_TURNIP_VERSION}" ]]; then
    echo "==> Pinned Mesa Turnip ${EXPECTED_TURNIP_VERSION} missing/outdated; fetching it"
    GX_DEFAULT_DRIVER="${STAGING}/default_driver" bash "${PROJECT_ROOT}/scripts/build/android/fetch-turnip.sh"
fi
grep -Fxq "${EXPECTED_TURNIP_VERSION}" "${STAGING}/default_driver/turnip-version.txt" || {
    echo "ERROR: APK packaging requires the pinned Mesa Turnip ${EXPECTED_TURNIP_VERSION} package"
    exit 1
}
test -s "${STAGING}/default_driver/meta.json" || {
    echo "ERROR: bundled Turnip meta.json is missing"
    exit 1
}
TURNIP_LIBRARY_NAME="$(grep -o '"libraryName"[[:space:]]*:[[:space:]]*"[^"]*"' "${STAGING}/default_driver/meta.json" | sed -E 's/.*"([^"]+)"$/\1/')"
if [[ -z "${TURNIP_LIBRARY_NAME}" || ! -s "${STAGING}/default_driver/${TURNIP_LIBRARY_NAME}" ]]; then
    echo "ERROR: bundled Turnip library named by meta.json is missing"
    exit 1
fi
TURNIP_DRIVER_SOURCE="${STAGING}/default_driver/${TURNIP_LIBRARY_NAME}"
TURNIP_SYMBOLS="$("${READELF}" --dyn-syms -W "${TURNIP_DRIVER_SOURCE}")"
if ! awk '$NF == "HMI" && $(NF-1) != "UND" { found=1 } END { exit !found }' <<<"${TURNIP_SYMBOLS}"; then
    echo "ERROR: ${TURNIP_LIBRARY_NAME} has no exported Android HAL HMI symbol"
    exit 1
fi
echo "==> Verified Mesa Android HAL module HMI in ${TURNIP_LIBRARY_NAME}"

GAME_LIB="$(find "${BUILD_DIR}" -name libmain.so -not -path "*/_deps/*" -print -quit 2>/dev/null)"
if [[ -z "${GAME_LIB}" ]]; then
    echo "ERROR: libmain.so not found — run ./scripts/build/android/build-android-zh.sh first."
    exit 1
fi

rm -rf "${JNILIBS}"
mkdir -p "${JNILIBS}"
cp "${GAME_LIB}" "${JNILIBS}/libmain.so"

# GeneralsX @feature Android port 15/09/2026 Optional second engine build.
#
# The simulation tick rate is fixed at compile time -- it selects an enum constant
# the whole engine reads and decides which fields GameLogic has -- so it cannot be a
# runtime setting. To offer it as one anyway, the APK carries both engines and the
# launcher loads whichever the player picked (GeneralsZHActivity.getLibraries()).
# Set GX_SECOND_GAME_LIB to the other build's libmain.so; build-dual-hz.sh does this.
if [[ -n "${GX_SECOND_GAME_LIB:-}" ]]; then
    if [[ ! -f "${GX_SECOND_GAME_LIB}" ]]; then
        echo "ERROR: GX_SECOND_GAME_LIB points at a file that does not exist: ${GX_SECOND_GAME_LIB}"
        exit 1
    fi
    cp "${GX_SECOND_GAME_LIB}" "${JNILIBS}/libmain60.so"
    echo "Packaging a second engine: libmain60.so ($(du -h "${GX_SECOND_GAME_LIB}" | cut -f1))"
fi

# GeneralsX @feature Android port 04/10/2026 The base game, Command & Conquer Generals, in the
# same APK: libgenerals.so (30 Hz) and, from build-dual-hz.sh, libgenerals60.so. The launcher
# loads one of the four (GeneralsZHActivity.getLibraries()).
BASE_GAME_LIB="$(find "${BUILD_DIR}" -name libgenerals.so -not -path "*/_deps/*" -print -quit 2>/dev/null)"
if [[ -n "${BASE_GAME_LIB}" ]]; then
    cp "${BASE_GAME_LIB}" "${JNILIBS}/libgenerals.so"
    echo "Packaging the base game: libgenerals.so ($(du -h "${BASE_GAME_LIB}" | cut -f1))"
fi
if [[ -n "${GX_SECOND_BASE_GAME_LIB:-}" ]]; then
    if [[ ! -f "${GX_SECOND_BASE_GAME_LIB}" ]]; then
        echo "ERROR: GX_SECOND_BASE_GAME_LIB points at a file that does not exist: ${GX_SECOND_BASE_GAME_LIB}"
        exit 1
    fi
    cp "${GX_SECOND_BASE_GAME_LIB}" "${JNILIBS}/libgenerals60.so"
    echo "Packaging the base game's second engine: libgenerals60.so ($(du -h "${GX_SECOND_BASE_GAME_LIB}" | cut -f1))"
fi

# Required runtime .so set. Fail loudly on any missing file: a stale or partial
# stage produces an APK that dies at System.loadLibrary / D3D init.
declare -a REQUIRED_LIBS=(
    "_deps/sdl3-build/libSDL3.so"
    "libdxvk_d3d8.so"
    "libdxvk_d3d9.so"
    "turnip-shim/libvulkad.so"
    "turnip-shim/libhook_impl.so"
    "turnip-shim/libmain_hook.so"
)
for rel in "${REQUIRED_LIBS[@]}"; do
    src="${BUILD_DIR}/${rel}"
    if [[ ! -f "${src}" ]]; then
        echo "ERROR: required library missing: ${src}"
        exit 1
    fi
    cp "${src}" "${JNILIBS}/"
done

# SDL3_image, openal, and gamespy are all DT_NEEDED by libmain.so — a runtime
# `dlopen` dependency, not an optional feature — so a missing one is a hard
# packaging failure, not a warning to ship past (a real device confirmed this
# the hard way: "libgamespy.so not found" at launch from a build that had only
# warned and shipped anyway). Each entry lists every path the corresponding
# FetchContent project is known to place its output at; gamespy's is the
# gotcha: GamespySDK's own CMakeLists.txt does
# `set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR})`, and
# CMAKE_BINARY_DIR names the OUTERMOST project's build dir even from inside a
# FetchContent'd subproject — so libgamespy.so lands at ${BUILD_DIR} directly,
# not under _deps/gamespy-build/ like every other FetchContent output here.
declare -a RUNTIME_LIB_CANDIDATES=(
    "libSDL3_image.so:_deps/sdl3_image-build/libSDL3_image.so"
    "libopenal.so:_deps/openal_soft-build/libopenal.so"
    "libgamespy.so:libgamespy.so"
)
for entry in "${RUNTIME_LIB_CANDIDATES[@]}"; do
    name="${entry%%:*}"
    primary_rel="${entry#*:}"
    src="${BUILD_DIR}/${primary_rel}"
    if [[ ! -f "${src}" ]]; then
        src="$(find "${BUILD_DIR}" -maxdepth 6 -name "${name}" -print -quit 2>/dev/null)"
    fi
    if [[ -z "${src}" || ! -f "${src}" ]]; then
        echo "ERROR: ${name} not found anywhere under ${BUILD_DIR} — libmain.so needs it at dlopen time and the APK will crash on launch without it."
        exit 1
    fi
    cp "${src}" "${JNILIBS}/"
done


# Stage the real Mesa Android HAL in nativeLibraryDir. The private namespace
# hook loads this exact soname when Android's Vulkan loader requests vulkan.<board>.so.
cp "${TURNIP_DRIVER_SOURCE}" "${JNILIBS}/libvulkan_freedreno.so"
for dep in "${STAGING}/default_driver/"*.so; do
    [[ -f "${dep}" ]] || continue
    base="$(basename "${dep}")"
    [[ "${base}" == "${TURNIP_LIBRARY_NAME}" ]] && continue
    [[ "${base}" == "libvulkan_freedreno.so" ]] && continue
    if [[ -e "${JNILIBS}/${base}" ]]; then
        if ! cmp -s "${dep}" "${JNILIBS}/${base}"; then
            echo "ERROR: Turnip dependency ${base} conflicts with an existing APK library"
            exit 1
        fi
    else
        cp "${dep}" "${JNILIBS}/${base}"
    fi
done

# These libraries are loaded by soname from ApplicationInfo.nativeLibraryDir.
# useLegacyPackaging=true in Gradle is required for the linker namespace paths.
for lib in libvulkad.so libhook_impl.so libmain_hook.so; do
    test -s "${JNILIBS}/${lib}" || {
        echo "ERROR: namespace shim library missing from nativeLibraryDir: ${lib}"
        exit 1
    }
done

# libc++_shared.so from the NDK (ANDROID_STL=c++_shared)
if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
    echo "ERROR: ANDROID_NDK_HOME must be set (for libc++_shared.so)."
    exit 1
fi
LIBCXX="$(find "${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt" -path "*/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" -type f -print -quit 2>/dev/null)"
if [[ -z "${LIBCXX}" ]]; then
    echo "ERROR: libc++_shared.so not found in the NDK sysroot."
    exit 1
fi
if [[ -e "${JNILIBS}/libc++_shared.so" ]]; then
    if ! cmp -s "${LIBCXX}" "${JNILIBS}/libc++_shared.so"; then
        echo "ERROR: Turnip bundle libc++_shared.so conflicts with the NDK runtime"
        exit 1
    fi
else
    cp "${LIBCXX}" "${JNILIBS}/"
fi

# Turnip-only Q92 test APK: do not package ANGLE's GLES/Vulkan libraries.
# The native backend selectors and DX8Wrapper both fail closed unless DXVK/Vulkan
# is selected, so these libraries would only add an unused alternate renderer.

# Opt-in Vulkan validation layer (SDL3Main.cpp dxvk_validation.txt marker,
# see docs/BUILD/ANDROID_SANDBOXED_LOCAL.md). Not required for the game to
# run -- skip with a warning instead of failing the build if it isn't
# staged, same as the diagnostic tool it is.
VVL_STAGED="${STAGING}/vulkan_validation/libVkLayer_khronos_validation.so"
if [[ ! -f "${VVL_STAGED}" ]]; then
    echo "==> Vulkan validation layer not staged yet; fetching"
    "${PROJECT_ROOT}/scripts/build/android/fetch-vulkan-validation-layer.sh" || true
fi
if [[ -f "${VVL_STAGED}" ]]; then
    cp "${VVL_STAGED}" "${JNILIBS}/"
else
    echo "WARNING: Vulkan validation layer not available -- dxvk_validation.txt will have no effect in this build."
fi

echo "==> Staged $(ls "${JNILIBS}" | wc -l | tr -d ' ') native libraries:"
ls -la "${JNILIBS}"

# --- 2. SDL3 Java glue -------------------------------------------------------
SDL_JAVA_SRC="${BUILD_DIR}/_deps/sdl3-src/android-project/app/src/main/java/org/libsdl/app"
if [[ ! -d "${SDL_JAVA_SRC}" ]]; then
    echo "ERROR: SDL3 Java sources not found at ${SDL_JAVA_SRC} (configure/build first)."
    exit 1
fi
rm -rf "${JAVA_SDL}"
mkdir -p "${JAVA_SDL}/org/libsdl/app"
cp "${SDL_JAVA_SRC}"/*.java "${JAVA_SDL}/org/libsdl/app/"
echo "==> Staged SDL3 Java glue ($(ls "${JAVA_SDL}/org/libsdl/app" | wc -l | tr -d ' ') files)"

# java-sdl/ is gitignored (re-staged from the vanilla SDL3 tarball above on
# every packaging run), so any GeneralsX-specific fix to this vendored glue
# code has to be reapplied here every time, not just edited in place -- see
# android/patches/*.patch. Patches are applied fresh against the just-copied
# vanilla source each run, so there's no idempotency concern the way the
# DXVK submodule patches (cmake/dx8.cmake) have to guard against.
PATCH_DIR="${SCRIPT_DIR}/../../../android/patches"
if [[ -d "${PATCH_DIR}" ]]; then
    for patch_file in "${PATCH_DIR}"/*.patch; do
        [[ -f "${patch_file}" ]] || continue
        echo "==> Applying $(basename "${patch_file}") to SDL3 Java glue"
        patch -p1 -d "${JAVA_SDL}" < "${patch_file}"
    done
fi

# --- 3. runtime assets -------------------------------------------------------
mkdir -p "${ASSETS}"

# Fonts (Liberation, renamed to the Windows names the game requests).
if [[ ! -f "${STAGING}/fonts/arial.ttf" ]]; then
    echo "==> Fonts not staged yet; fetching Liberation fonts"
    GX_FONTS="${STAGING}/fonts" "${PROJECT_ROOT}/scripts/build/ios/stage-fonts.sh"
fi
rm -rf "${ASSETS}/fonts"
cp -R "${STAGING}/fonts" "${ASSETS}/fonts"

# dxvk.conf — Android R8 test: 8x aniso, GPL Auto, four pipeline workers, quiet logs.
if [[ -f "${STAGING}/dxvk.conf" ]]; then
    cp "${STAGING}/dxvk.conf" "${ASSETS}/dxvk.conf"
else
    cat > "${ASSETS}/dxvk.conf" <<'EOF'
# DXVK configuration for GeneralsX Zero Hour on Android.
# Read from the game's working directory at startup.
dxvk.logLevel = none
# R8 experiment: cap anisotropy at 8x to test GPU texture-sampling cost on Adreno 620.
# DXVK_CONFIG in SDL3Main.cpp enforces the same value for existing installs.
d3d9.samplerAnisotropy = 8
# Background memory defragmentation corrupted the allocation pool on a real
# Adreno device (use-after-free crash in createAllocation; upstream has the
# same class of workaround for Intel ANV, dxvk issue #4395). SDL3Main.cpp
# also forces this via DXVK_CONFIG so existing installs with an older
# dxvk.conf in their game folder are covered too.
dxvk.enableMemoryDefrag = False
# GPL is enabled automatically on supported drivers; limit background workers on Q92.
dxvk.enableGraphicsPipelineLibrary = Auto
dxvk.numCompilerThreads = 4
EOF
fi

# DefaultOptions.ini — seed full detail on first run: the 2003 GPU auto-detect
# doesn't know "Adreno 830" and would silently pick Low LOD + quarter-res textures.
if [[ -f "${STAGING}/DefaultOptions.ini" ]]; then
    cp "${STAGING}/DefaultOptions.ini" "${ASSETS}/DefaultOptions.ini"
else
    cat > "${ASSETS}/DefaultOptions.ini" <<'EOF'
AntiAliasing = 1
BuildingOcclusion = yes
DynamicLOD = no
ExtraAnimations = yes
GameSpyIPAddress = 0.0.0.0
HeatEffects = yes
IPAddress = 0.0.0.0
IdealStaticGameLOD = High
Retaliation = yes
ShowSoftWaterEdge = yes
ShowTrees = yes
StaticGameLOD = High
TextureReduction = 0
UseAlternateMouse = no
UseCloudMap = yes
UseDoubleClickAttackMove = no
UseLightMap = yes
UseShadowDecals = yes
UseShadowVolumes = yes
EOF
fi

# Preserve the bundle assets for SetupActivity's first-run integrity/version check.
rm -rf "${DEFAULT_DRIVER_ASSETS}"
mkdir -p "${DEFAULT_DRIVER_ASSETS}"
cp -R "${STAGING}/default_driver/." "${DEFAULT_DRIVER_ASSETS}/"

# GeneralsX @note Android port 11/07/2026 the GeneralsOnline lobby screens
# (WOLWelcomeMenu.wnd, WOLCustomLobby.wnd, WOLQuickMatchMenu.wnd,
# PopupPlayerInfo.wnd, WOLBuddyOverlay.wnd, OptionsMenu.wnd) are NOT custom
# assets we ship -- the real GeneralsOnline client reuses these unmodified,
# original Zero Hour .wnd files exactly as they already ship inside the base
# game's own .big archives (the user's copied game data). Only the C++
# callback/backend logic needed porting (see GUICallbacks/Menus/WOL*.cpp);
# there is nothing to stage here.

echo "==> Staged APK assets:"
find "${ASSETS}" -type f | sed "s|${ASSETS}/|    |"
find "${DEFAULT_DRIVER_ASSETS}" -type f | sed "s|${DEFAULT_DRIVER_ASSETS}/|    default_driver/|"

# --- 3b. engine build number ---------------------------------------------------
# GeneralsX @feature Android port 27/09/2026 The launcher's update check (UpdateManager.java)
# only runs a downloaded engine whose build number is higher than the APK's own. The number is
# the commit count of the tree the engine was built from, so later builds always sort higher.
ENGINE_BUILD="$(git -C "${PROJECT_ROOT}" rev-list --count HEAD 2>/dev/null || echo 0)"
echo "${ENGINE_BUILD}" > "${ANDROID_DIR}/app/src/main/assets/engine_build.txt"
# GeneralsX @feature Android port 18/10/2026 Update channel (UpdateManager.isTestChannel): a test
# build reads the updates-test branch, a release the updates branch. Releases leave it unset.
CHANNEL_FILE="${ANDROID_DIR}/app/src/main/assets/update_channel.txt"
if [[ "${GX_UPDATE_CHANNEL:-}" == "test" ]]; then
    echo "test" > "${CHANNEL_FILE}"
    echo "==> Update channel: test (updates-test branch)"
else
    rm -f "${CHANNEL_FILE}"
    echo "==> Update channel: release (updates branch)"
fi
echo "==> Engine build number: ${ENGINE_BUILD}"

# --- 4. gradle ---------------------------------------------------------------
cd "${ANDROID_DIR}"
GRADLE_CMD=""
if [[ -x "./gradlew" ]]; then
    GRADLE_CMD="./gradlew"
elif command -v gradle >/dev/null 2>&1; then
    GRADLE_CMD="gradle"
else
    echo "ERROR: no gradle wrapper and no 'gradle' on PATH."
    echo "       Either install Gradle 8.x (sdkman/brew/apt) or open android/ once in"
    echo "       Android Studio (which generates the wrapper), then re-run this script."
    exit 1
fi
# versionCode/versionName are managed by hand in android/app/build.gradle
# (versionCode must strictly increase for Android to accept installing one
# APK "over" another via a normal tap install; adb install -r doesn't care).
# GX_ANDROID_VERSION_CODE / GX_ANDROID_VERSION_NAME let a manual CI dispatch
# (or a local one-off build) override either without editing build.gradle;
# leave both unset to just build whatever is committed there.
# (Plain string, not a bash array: an empty array expanded with "${arr[@]}"
# under `set -u` throws "unbound variable" on bash < 4.4 — still the default
# /bin/bash on macOS, which this script also runs on.)
GRADLE_VERSION_ARG=""
if [[ -n "${GX_ANDROID_VERSION_CODE:-}" ]]; then
    GRADLE_VERSION_ARG="-PandroidVersionCode=${GX_ANDROID_VERSION_CODE}"
fi
if [[ -n "${GX_ANDROID_VERSION_NAME:-}" ]]; then
    GRADLE_VERSION_ARG="${GRADLE_VERSION_ARG} -PandroidVersionName=${GX_ANDROID_VERSION_NAME}"
fi

echo "==> ${GRADLE_CMD} assembleDebug ${GRADLE_VERSION_ARG}"
"${GRADLE_CMD}" assembleDebug ${GRADLE_VERSION_ARG}

APK="${ANDROID_DIR}/app/build/outputs/apk/debug/app-debug.apk"
if [[ ! -f "${APK}" ]]; then
    echo "ERROR: expected APK not found at ${APK}"
    exit 1
fi
echo "==> APK: ${APK}"
APK_ENTRIES="$(unzip -Z1 "${APK}")"
for lib in libvulkad.so libhook_impl.so libmain_hook.so libvulkan_freedreno.so; do
    if ! grep -Fxq "lib/arm64-v8a/${lib}" <<<"${APK_ENTRIES}"; then
        echo "ERROR: APK is missing required Turnip namespace runtime library ${lib}"
        exit 1
    fi
done
echo "==> Verified Turnip namespace shim and driver libraries in APK"

if [[ $DO_INSTALL -eq 1 ]]; then
    command -v adb >/dev/null 2>&1 || { echo "ERROR: adb not found on PATH"; exit 1; }
    echo "==> adb install -r"
    adb install -r "${APK}"
    echo "==> Installed. Game data goes to:"
    echo "    /storage/emulated/0/Android/data/com.generalsx.zerohour/files/"
    echo "    e.g.: adb push ~/GeneralsX/GeneralsZH/. /storage/emulated/0/Android/data/com.generalsx.zerohour/files/"
fi
