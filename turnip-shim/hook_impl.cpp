// SPDX-License-Identifier: BSD-2-Clause
// Android linker-namespace HAL redirection adapted from NetherSX2-Turnip.
// Every Vulkan HAL failure is terminal; there is no Qualcomm fallback.
#include <initializer_list>
#include <cstring>
#include <dlfcn.h>
#include <android/dlext.h>
#include <android/log.h>
#include "android_linker_ns.h"
#include "hook_impl.h"
#include "hook_impl_params.h"
#define TAG "Q92TurnipHook"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)
static const HookImplParams *hook_params = nullptr;

extern "C" __attribute__((visibility("default")))
void init_hook_param(const void *param) {
    hook_params = static_cast<const HookImplParams *>(param);
}

static bool is_vulkan_hal_name(const char *filename) {
    if (!filename) return false;
    const char *base = strrchr(filename, '/');
    base = base ? base + 1 : filename;
    const size_t length = strlen(base);
    return length > 10 && strncmp(base, "vulkan.", 7) == 0
        && strcmp(base + length - 3, ".so") == 0;
}

extern "C" __attribute__((visibility("default")))
void *hook_android_dlopen_ext(const char *filename, int flags, const android_dlextinfo *extinfo) {
    if (!is_vulkan_hal_name(filename))
        return android_dlopen_ext(filename, flags, extinfo);
    if (!hook_params || !extinfo || !(extinfo->flags & ANDROID_DLEXT_USE_NAMESPACE)
        || !extinfo->library_namespace) {
        LOGE("Rejecting Vulkan HAL request without a valid linker namespace: %s", filename);
        return nullptr;
    }
    if (!linkernsbypass_load_status()) {
        LOGE("Private linker namespace resolver is unavailable");
        return nullptr;
    }
    LOGI("Intercepting Android Vulkan HAL request: %s", filename);
    auto driverNs = android_create_namespace(filename, hook_params->customDriverDir.c_str(),
        hook_params->hookLibDir.c_str(), ANDROID_NAMESPACE_TYPE_SHARED, nullptr, extinfo->library_namespace);
    if (!driverNs) {
        const char *error = dlerror();
        LOGE("Could not create Turnip driver namespace: %s", error ? error : "unknown");
        return nullptr;
    }
    if (android_link_namespaces)
        android_link_namespaces(driverNs, nullptr, "libandroid.so");

    auto childHook = linkernsbypass_namespace_dlopen("libhook_impl.so", RTLD_NOW, driverNs);
    if (!childHook) {
        const char *error = dlerror();
        LOGE("Could not load child hook implementation: %s", error ? error : "unknown");
        return nullptr;
    }
    auto initChild = reinterpret_cast<void (*)(const void *)>(dlsym(childHook, "init_hook_param"));
    if (!initChild) {
        LOGE("Child hook implementation has no init_hook_param");
        return nullptr;
    }
    initChild(hook_params);

    auto driverExt = *extinfo;
    driverExt.library_namespace = driverNs;
    void *driver = android_dlopen_ext(hook_params->customDriverName.c_str(), flags, &driverExt);
    if (!driver) {
        const char *error = dlerror();
        LOGE("Turnip HAL load failed (%s): %s", hook_params->customDriverName.c_str(),
             error ? error : "no linker error");
        return nullptr;
    }
    LOGI("Loaded bundled Turnip HAL: %s", hook_params->customDriverName.c_str());
    return driver;
}

extern "C" __attribute__((visibility("default")))
void *hook_android_load_sphal_library(const char *filename, int flags) {
    if (!is_vulkan_hal_name(filename)) {
        LOGE("Rejecting unexpected SP-HAL request: %s", filename ? filename : "(null)");
        return nullptr;
    }
    if (!linkernsbypass_load_status() || !android_get_exported_namespace) {
        LOGE("Android exported-namespace resolver is unavailable");
        return nullptr;
    }
    for (const char *name : {"sphal", "vendor", "default"}) {
        auto vendorNs = android_get_exported_namespace(name);
        if (!vendorNs) continue;
        android_dlextinfo ext{};
        ext.flags = ANDROID_DLEXT_USE_NAMESPACE;
        ext.library_namespace = vendorNs;
        return hook_android_dlopen_ext(filename, flags, &ext);
    }
    LOGE("No exported SP-HAL/vendor namespace available for Vulkan HAL");
    return nullptr;
}
