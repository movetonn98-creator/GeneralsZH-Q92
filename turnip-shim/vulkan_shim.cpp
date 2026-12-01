// SPDX-License-Identifier: BSD-2-Clause
// Minimal NetherSX2-derived Vulkan loader shim for GeneralsZH.
#define VK_USE_PLATFORM_ANDROID_KHR 1
#include <android/log.h>
#include <dlfcn.h>
#include <link.h>
#include <limits.h>
#include <cstdio>
#include <cstring>
#include <new>
#include <vector>
#include <vulkan/vulkan.h>
#include "android_linker_ns.h"
#include "hook_impl_params.h"
#define TAG "Q92TurnipShim"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)
void public_resolve_linker_symbols();
static void *g_system_vulkan = nullptr;
static void *g_main_hook = nullptr;
static uint32_t (*g_redirect_count)() = nullptr;
static int g_status = 0;
static char g_error[512] = {};
static char g_library_dir[PATH_MAX] = {};
static HookImplParams *g_hook_params = nullptr;

static void fail(const char *message) {
    snprintf(g_error, sizeof(g_error), "%s", message ? message : "unknown initialization error");
    LOGE("%s", g_error);
}
static PFN_vkGetInstanceProcAddr real_gipa() {
    if (!g_system_vulkan) return nullptr;
    return reinterpret_cast<PFN_vkGetInstanceProcAddr>(dlsym(g_system_vulkan, "vkGetInstanceProcAddr"));
}
static bool probe_turnip_and_android_wsi() {
    auto gipa = real_gipa();
    if (!gipa) { fail("Private Android Vulkan loader has no vkGetInstanceProcAddr"); return false; }
    auto enumerateExtensions = reinterpret_cast<PFN_vkEnumerateInstanceExtensionProperties>(
        gipa(VK_NULL_HANDLE, "vkEnumerateInstanceExtensionProperties"));
    auto createInstance = reinterpret_cast<PFN_vkCreateInstance>(gipa(VK_NULL_HANDLE, "vkCreateInstance"));
    if (!enumerateExtensions || !createInstance) {
        fail("Vulkan loader is missing global instance entry points"); return false;
    }
    uint32_t extensionCount = 0;
    VkResult result = enumerateExtensions(nullptr, &extensionCount, nullptr);
    if (result != VK_SUCCESS || extensionCount == 0 || extensionCount > 4096) {
        fail("Could not enumerate Vulkan instance extensions"); return false;
    }
    std::vector<VkExtensionProperties> extensions(extensionCount);
    result = enumerateExtensions(nullptr, &extensionCount, extensions.data());
    if (result != VK_SUCCESS) { fail("Could not read Vulkan instance extension list"); return false; }
    bool hasSurface = false, hasAndroidSurface = false;
    for (const auto &extension : extensions) {
        hasSurface |= strcmp(extension.extensionName, "VK_KHR_surface") == 0;
        hasAndroidSurface |= strcmp(extension.extensionName, "VK_KHR_android_surface") == 0;
    }
    if (!hasSurface || !hasAndroidSurface) {
        fail("Android WSI extensions VK_KHR_surface/VK_KHR_android_surface are unavailable"); return false;
    }
    VkApplicationInfo app{};
    app.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
    app.pApplicationName = "GeneralsZH Turnip namespace preflight";
    app.apiVersion = VK_API_VERSION_1_1;
    const char *wsi[] = {"VK_KHR_surface", "VK_KHR_android_surface"};
    VkInstanceCreateInfo ci{};
    ci.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
    ci.pApplicationInfo = &app;
    ci.enabledExtensionCount = 2;
    ci.ppEnabledExtensionNames = wsi;
    VkInstance instance = VK_NULL_HANDLE;
    result = createInstance(&ci, nullptr, &instance);
    if (result != VK_SUCCESS || instance == VK_NULL_HANDLE) {
        snprintf(g_error, sizeof(g_error), "vkCreateInstance preflight failed: VkResult=%d", result);
        LOGE("%s", g_error); return false;
    }
    auto destroyInstance = reinterpret_cast<PFN_vkDestroyInstance>(gipa(instance, "vkDestroyInstance"));
    auto enumeratePhysicalDevices = reinterpret_cast<PFN_vkEnumeratePhysicalDevices>(
        gipa(instance, "vkEnumeratePhysicalDevices"));
    auto getProperties = reinterpret_cast<PFN_vkGetPhysicalDeviceProperties>(
        gipa(instance, "vkGetPhysicalDeviceProperties"));
    auto createAndroidSurface = gipa(instance, "vkCreateAndroidSurfaceKHR");
    auto destroySurface = gipa(instance, "vkDestroySurfaceKHR");
    if (!destroyInstance || !enumeratePhysicalDevices || !getProperties || !createAndroidSurface || !destroySurface) {
        if (destroyInstance) destroyInstance(instance, nullptr);
        fail("Vulkan loader lacks required Android WSI/physical-device entry points"); return false;
    }
    uint32_t deviceCount = 0;
    result = enumeratePhysicalDevices(instance, &deviceCount, nullptr);
    if (result != VK_SUCCESS || deviceCount == 0 || deviceCount > 64) {
        destroyInstance(instance, nullptr);
        snprintf(g_error, sizeof(g_error), "Turnip exposed no physical devices: VkResult=%d count=%u", result, deviceCount);
        LOGE("%s", g_error); return false;
    }
    std::vector<VkPhysicalDevice> devices(deviceCount);
    result = enumeratePhysicalDevices(instance, &deviceCount, devices.data());
    if (result != VK_SUCCESS || devices.empty()) {
        destroyInstance(instance, nullptr);
        fail("Turnip physical-device enumeration failed"); return false;
    }
    VkPhysicalDeviceProperties properties{};
    getProperties(devices[0], &properties);
    const uint32_t redirects = g_redirect_count ? g_redirect_count() : 0;
    destroyInstance(instance, nullptr);
    if (redirects == 0) {
        fail("Android Vulkan loader did not route a HAL request through the Turnip interposer; Qualcomm fallback is forbidden");
        return false;
    }
    LOGI("Verified Turnip HAL: device=%s driverVersion=0x%08x redirects=%u; Android WSI entry points are present",
         properties.deviceName, properties.driverVersion, redirects);
    return true;
}
static bool initialize_shim(void *self_address) {
    public_resolve_linker_symbols();
    if (!linkernsbypass_load_status()) {
        fail("Android linker private-symbol resolver failed (API 28+ namespace bypass unavailable)"); return false;
    }
    Dl_info info{};
    if (!dladdr(self_address, &info) || !info.dli_fname) {
        fail("dladdr could not locate libvulkad.so"); return false;
    }
    snprintf(g_library_dir, sizeof(g_library_dir), "%s", info.dli_fname);
    char *slash = strrchr(g_library_dir, '/');
    if (!slash) { fail("libvulkad.so path has no directory component"); return false; }
    slash[1] = '\0';
    LOGI("Native library directory: %s", g_library_dir);
    auto hookNs = android_create_namespace("q92-turnip-loader", g_library_dir, nullptr,
        ANDROID_NAMESPACE_TYPE_SHARED, nullptr, nullptr);
    if (!hookNs) { fail("Could not create the Turnip Vulkan loader namespace"); return false; }
    if (!linkernsbypass_link_namespace_to_default_all_libs(hookNs)) {
        fail("Could not link system libraries into the Turnip Vulkan loader namespace"); return false;
    }
    auto hookImpl = linkernsbypass_namespace_dlopen("libhook_impl.so", RTLD_NOW, hookNs);
    if (!hookImpl) { fail("Could not load libhook_impl.so into the Turnip namespace"); return false; }
    auto initHook = reinterpret_cast<void (*)(const void *)>(dlsym(hookImpl, "init_hook_param"));
    if (!initHook) { fail("libhook_impl.so does not export init_hook_param"); return false; }
    g_hook_params = new (std::nothrow) HookImplParams(
        Q92_DRIVER_CUSTOM, g_library_dir, g_library_dir, "libvulkan_freedreno.so");
    if (!g_hook_params) { fail("Could not allocate Turnip hook parameters"); return false; }
    initHook(g_hook_params);
    g_main_hook = linkernsbypass_namespace_dlopen("libmain_hook.so", RTLD_GLOBAL, hookNs);
    if (!g_main_hook) { fail("Could not load libmain_hook.so as a global namespace interposer"); return false; }
    g_redirect_count = reinterpret_cast<uint32_t (*)()>(dlsym(g_main_hook, "q92_turnip_redirect_count"));
    if (!g_redirect_count) { fail("libmain_hook.so does not export the Turnip redirect counter"); return false; }
    g_system_vulkan = linkernsbypass_namespace_dlopen_unique(
        "/system/lib64/libvulkan.so", nullptr, RTLD_NOW, hookNs);
    if (!g_system_vulkan) {
        fail("Could not load a private SONAME-patched /system/lib64/libvulkan.so"); return false;
    }
    if (!probe_turnip_and_android_wsi()) return false;
    g_status = 1;
    LOGI("Turnip namespace shim initialization completed successfully");
    return true;
}
static void shim_init() __attribute__((constructor));
static void shim_init() { initialize_shim(reinterpret_cast<void *>(shim_init)); }

extern "C" __attribute__((visibility("default")))
int q92_turnip_shim_status(void) { return g_status; }
extern "C" __attribute__((visibility("default")))
const char *q92_turnip_shim_error(void) { return g_error; }
extern "C" __attribute__((visibility("default")))
PFN_vkVoidFunction VKAPI_CALL vkGetInstanceProcAddr(VkInstance instance, const char *name) {
    auto gipa = real_gipa(); return gipa ? gipa(instance, name) : nullptr;
}
extern "C" __attribute__((visibility("default")))
VKAPI_ATTR VkResult VKAPI_CALL vkCreateInstance(const VkInstanceCreateInfo *ci,
    const VkAllocationCallbacks *allocator, VkInstance *instance) {
    auto gipa = real_gipa();
    auto fn = gipa ? reinterpret_cast<PFN_vkCreateInstance>(gipa(VK_NULL_HANDLE, "vkCreateInstance")) : nullptr;
    return fn ? fn(ci, allocator, instance) : VK_ERROR_INITIALIZATION_FAILED;
}
extern "C" __attribute__((visibility("default")))
VKAPI_ATTR VkResult VKAPI_CALL vkEnumerateInstanceExtensionProperties(const char *layer,
    uint32_t *count, VkExtensionProperties *properties) {
    auto gipa = real_gipa();
    auto fn = gipa ? reinterpret_cast<PFN_vkEnumerateInstanceExtensionProperties>(
        gipa(VK_NULL_HANDLE, "vkEnumerateInstanceExtensionProperties")) : nullptr;
    return fn ? fn(layer, count, properties) : VK_ERROR_INITIALIZATION_FAILED;
}
extern "C" __attribute__((visibility("default")))
VKAPI_ATTR VkResult VKAPI_CALL vkEnumerateInstanceLayerProperties(uint32_t *count, VkLayerProperties *properties) {
    auto gipa = real_gipa();
    auto fn = gipa ? reinterpret_cast<PFN_vkEnumerateInstanceLayerProperties>(
        gipa(VK_NULL_HANDLE, "vkEnumerateInstanceLayerProperties")) : nullptr;
    return fn ? fn(count, properties) : VK_ERROR_INITIALIZATION_FAILED;
}
extern "C" __attribute__((visibility("default")))
VKAPI_ATTR VkResult VKAPI_CALL vkEnumerateInstanceVersion(uint32_t *version) {
    auto gipa = real_gipa();
    auto fn = gipa ? reinterpret_cast<PFN_vkEnumerateInstanceVersion>(
        gipa(VK_NULL_HANDLE, "vkEnumerateInstanceVersion")) : nullptr;
    return fn ? fn(version) : VK_ERROR_INCOMPATIBLE_DRIVER;
}
