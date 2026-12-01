# Direct Mesa Turnip ICD loading for Android.
# ByteHook redirects Android's own Vulkan loader at its HAL dlopen boundary;
# the system loader continues to provide Android WSI and dispatch tables.
if(ANDROID)
    include(FetchContent)

    FetchContent_Declare(
        bytehook
        GIT_REPOSITORY https://github.com/bytedance/bhook.git
        GIT_TAG v1.0.10
        GIT_SHALLOW TRUE
        SOURCE_SUBDIR bytehook/src/main/cpp
    )
    FetchContent_MakeAvailable(bytehook)

    if(NOT TARGET bytehook)
        message(FATAL_ERROR "ByteHook target was not created")
    endif()
    # Upstream enables -Weverything -Werror. Keep diagnostics but do not let
    # upstream compiler-version warnings abort this project's Android build.
    target_compile_options(bytehook PRIVATE -Wno-error)
    set_target_properties(bytehook PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "\${CMAKE_BINARY_DIR}/turnip-hal"
    )

    add_library(turnip_hal SHARED
        "\${CMAKE_SOURCE_DIR}/Core/Main/TurnipHalShim.cpp"
    )
    set_target_properties(turnip_hal PROPERTIES
        OUTPUT_NAME "turnip_hal"
        CXX_STANDARD 17
        CXX_STANDARD_REQUIRED YES
        CXX_VISIBILITY_PRESET hidden
        VISIBILITY_INLINES_HIDDEN YES
        LIBRARY_OUTPUT_DIRECTORY "\${CMAKE_BINARY_DIR}/turnip-hal"
    )
endif()
