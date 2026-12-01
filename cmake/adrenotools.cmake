# GeneralsX @feature Android port 10/07/2026 libadrenotools
# (https://github.com/bylaws/libadrenotools, BSD-2-Clause) loads the pinned
# Mesa Turnip Vulkan driver for this Q92-only test APK. Its linker-namespace
# hook redirects later libvulkan.so loads, including DXVK's internal loader.
# The hook is patched fail-closed: if the custom driver cannot be loaded,
# it returns nullptr instead of silently opening the stock Qualcomm ICD.
# TryLoadCustomVulkanDriver() in SDL3Main.cpp must run before SDL's Vulkan
# loader so the Turnip hook is installed first.
#
# This is Adreno-only: Turnip has no Mali backend, so it cannot help phones
# whose GPU is Mali (e.g. the Mali-G76 case documented in SDL3Main.cpp).
# What it DOES help: Adreno phones whose stock driver reports Vulkan 1.1/1.2
# while DXVK 2.6 needs 1.3 -- exactly the ceiling AndroidManifest.xml's
# uses-feature currently documents.
#
# custom_driver.cfg is now always populated with the one bundled Turnip build
# by SetupActivity.applyRecommendedDriverIfNeeded(). The native loader refuses
# to start if the pinned package or the hook is unavailable; no Qualcomm
# stock-driver path is permitted in this experimental APK.
if(ANDROID)
    set(GEN_INSTALL_TARGET OFF CACHE BOOL "" FORCE)
    FetchContent_Declare(
        adrenotools
        GIT_REPOSITORY https://github.com/bylaws/libadrenotools.git
        GIT_TAG        8fae8ce254dfc1344527e05301e43f37dea2df80
        GIT_SUBMODULES_RECURSE TRUE
    )
    FetchContent_MakeAvailable(adrenotools)

    # Upstream libadrenotools falls back to the system/vendor Vulkan driver
    # when its custom ICD cannot be opened. That behavior would invalidate
    # this Turnip-only experiment, so patch the hook after FetchContent has
    # populated it. The marker makes this idempotent across cached builds.
    set(ADRENOTOOLS_HOOK_IMPL "${adrenotools_SOURCE_DIR}/src/hook/hook_impl.cpp")
    file(READ "${ADRENOTOOLS_HOOK_IMPL}" ADRENOTOOLS_HOOK_CONTENT)
    string(FIND "${ADRENOTOOLS_HOOK_CONTENT}" "TURNIP_ONLY_NO_STOCK_FALLBACK" ADRENOTOOLS_TURNIP_PATCHED)
    if(ADRENOTOOLS_TURNIP_PATCHED EQUAL -1)
        find_program(ADRENOTOOLS_GIT_EXECUTABLE git REQUIRED)
        execute_process(
            COMMAND "${ADRENOTOOLS_GIT_EXECUTABLE}" apply "${PROJECT_SOURCE_DIR}/Patches/adrenotools-turnip-fail-closed.patch"
            WORKING_DIRECTORY "${adrenotools_SOURCE_DIR}"
            RESULT_VARIABLE ADRENOTOOLS_PATCH_RESULT
            OUTPUT_VARIABLE ADRENOTOOLS_PATCH_OUT
            ERROR_VARIABLE ADRENOTOOLS_PATCH_ERR
        )
        if(NOT ADRENOTOOLS_PATCH_RESULT EQUAL 0)
            message(FATAL_ERROR "Failed to apply Turnip-only libadrenotools patch: ${ADRENOTOOLS_PATCH_ERR}")
        endif()
        file(READ "${ADRENOTOOLS_HOOK_IMPL}" ADRENOTOOLS_HOOK_CONTENT)
        string(FIND "${ADRENOTOOLS_HOOK_CONTENT}" "TURNIP_ONLY_NO_STOCK_FALLBACK" ADRENOTOOLS_TURNIP_PATCHED)
        if(ADRENOTOOLS_TURNIP_PATCHED EQUAL -1)
            message(FATAL_ERROR "Turnip-only libadrenotools patch did not apply")
        endif()
    endif()
    message(STATUS "libadrenotools: pinned Mesa Turnip enabled; vendor Vulkan fallback disabled")
endif()
