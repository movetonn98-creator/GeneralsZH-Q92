# NetherSX2-derived Android Vulkan loader namespace shim.
if(ANDROID)
    set(Q92_TURNIP_SHIM_DIR "${CMAKE_BINARY_DIR}/turnip-shim")
    add_library(q92_linkernsbypass STATIC
        ${PROJECT_SOURCE_DIR}/turnip-shim/android_linker_ns.cpp
        ${PROJECT_SOURCE_DIR}/turnip-shim/elf_soname_patcher.cpp
    )
    set_target_properties(q92_linkernsbypass PROPERTIES POSITION_INDEPENDENT_CODE ON)
    target_include_directories(q92_linkernsbypass PUBLIC ${PROJECT_SOURCE_DIR}/turnip-shim)
    target_compile_features(q92_linkernsbypass PUBLIC cxx_std_20)

    add_library(q92_hook_impl SHARED ${PROJECT_SOURCE_DIR}/turnip-shim/hook_impl.cpp)
    set_target_properties(q92_hook_impl PROPERTIES OUTPUT_NAME hook_impl
        LIBRARY_OUTPUT_DIRECTORY "${Q92_TURNIP_SHIM_DIR}" CXX_STANDARD 20
        CXX_STANDARD_REQUIRED ON CXX_VISIBILITY_PRESET default)
    target_include_directories(q92_hook_impl PRIVATE ${PROJECT_SOURCE_DIR}/turnip-shim)
    target_link_libraries(q92_hook_impl PRIVATE q92_linkernsbypass log dl android)
    target_link_options(q92_hook_impl PRIVATE -static-libstdc++)

    add_library(q92_main_hook SHARED ${PROJECT_SOURCE_DIR}/turnip-shim/main_hook.c)
    set_target_properties(q92_main_hook PROPERTIES OUTPUT_NAME main_hook
        LIBRARY_OUTPUT_DIRECTORY "${Q92_TURNIP_SHIM_DIR}" C_VISIBILITY_PRESET default)
    target_include_directories(q92_main_hook PRIVATE ${PROJECT_SOURCE_DIR}/turnip-shim)
    target_link_libraries(q92_main_hook PRIVATE q92_hook_impl log dl)
    target_link_options(q92_main_hook PRIVATE "-Wl,-z,global")

    add_library(q92_vulkad SHARED ${PROJECT_SOURCE_DIR}/turnip-shim/vulkan_shim.cpp)
    set_target_properties(q92_vulkad PROPERTIES OUTPUT_NAME vulkad
        LIBRARY_OUTPUT_DIRECTORY "${Q92_TURNIP_SHIM_DIR}" CXX_STANDARD 20
        CXX_STANDARD_REQUIRED ON CXX_VISIBILITY_PRESET default)
    target_include_directories(q92_vulkad PRIVATE ${PROJECT_SOURCE_DIR}/turnip-shim)
    target_link_libraries(q92_vulkad PRIVATE q92_linkernsbypass log dl android)
    target_link_options(q92_vulkad PRIVATE -static-libstdc++)

    add_custom_target(q92_turnip_vulkan_shim DEPENDS q92_vulkad q92_hook_impl q92_main_hook)
endif()
