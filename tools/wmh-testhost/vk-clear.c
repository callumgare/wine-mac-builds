/* A Windows program for testing host mode's view layers (Metal through
 * winevulkan and MoltenVK) without Direct3D: a 400x300 window whose
 * Vulkan swap chain is cleared to one colour (0xff0040ff by default) and
 * presented 60 times a second until the window closes or <seconds> pass.
 *
 *   vk-clear.exe [seconds [rrggbb]]
 *
 * Prints the swap chain's size and how many frames it presented, then
 * destroys everything it made. Uses only
 * vulkan-1.dll's exports, loaded at run time.
 *
 * Build (in a Wine source tree, for Wine's vulkan.h):
 *   x86_64-w64-mingw32-clang -O1 -I<wine>/include -o vk-clear.exe vk-clear.c
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include "wine/vulkan.h"

#define FN(name) static PFN_##name p##name
FN(vkGetInstanceProcAddr); FN(vkCreateInstance); FN(vkEnumeratePhysicalDevices);
FN(vkGetPhysicalDeviceQueueFamilyProperties); FN(vkGetPhysicalDeviceSurfaceSupportKHR);
FN(vkCreateDevice); FN(vkGetDeviceQueue); FN(vkCreateWin32SurfaceKHR);
FN(vkGetPhysicalDeviceSurfaceCapabilitiesKHR); FN(vkGetPhysicalDeviceSurfaceFormatsKHR);
FN(vkCreateSwapchainKHR); FN(vkGetSwapchainImagesKHR); FN(vkAcquireNextImageKHR);
FN(vkQueuePresentKHR); FN(vkCreateCommandPool); FN(vkAllocateCommandBuffers);
FN(vkBeginCommandBuffer); FN(vkEndCommandBuffer); FN(vkCmdPipelineBarrier);
FN(vkCmdClearColorImage); FN(vkQueueSubmit); FN(vkQueueWaitIdle); FN(vkCreateSemaphore);
FN(vkResetCommandBuffer); FN(vkDeviceWaitIdle); FN(vkDestroySwapchainKHR); FN(vkDestroySurfaceKHR);
FN(vkDestroyDevice); FN(vkDestroyInstance); FN(vkDestroySemaphore); FN(vkDestroyCommandPool);

static int closed;

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_CLOSE) { closed = 1; return 0; }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

#define CHECK(x) do { VkResult r_ = (x); if (r_ != VK_SUCCESS) { printf("vk-clear: %s failed: %d\n", #x, r_); return 1; } } while (0)

static void barrier(VkCommandBuffer cb, VkImage image, VkImageLayout from, VkImageLayout to)
{
    VkImageMemoryBarrier b = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER };
    b.srcAccessMask = from == VK_IMAGE_LAYOUT_UNDEFINED ? 0 : VK_ACCESS_TRANSFER_WRITE_BIT;
    b.dstAccessMask = to == VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL ? VK_ACCESS_TRANSFER_WRITE_BIT : 0;
    b.oldLayout = from;
    b.newLayout = to;
    b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
    b.image = image;
    b.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
    b.subresourceRange.levelCount = b.subresourceRange.layerCount = 1;
    pvkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0,
                          0, NULL, 0, NULL, 1, &b);
}

int main(int argc, char **argv)
{
    double seconds = argc > 1 ? atof(argv[1]) : 10;
    unsigned int rgb = argc > 2 ? strtoul(argv[2], NULL, 16) : 0xff0040;
    VkClearColorValue colour = { { ((rgb >> 16) & 0xff) / 255.0f, ((rgb >> 8) & 0xff) / 255.0f, (rgb & 0xff) / 255.0f, 1.0f } };
    HMODULE vk = LoadLibraryA("vulkan-1.dll");
    WNDCLASSA wc = { 0 };
    HWND hwnd;
    VkInstance instance;
    VkPhysicalDevice phys[8];
    uint32_t nphys = 8, qf = 0, nfmt = 1, nimages = 8, frames = 0, i;
    VkDevice device;
    VkQueue queue;
    VkSurfaceKHR surface;
    VkSurfaceCapabilitiesKHR caps;
    VkSurfaceFormatKHR fmt;
    VkSwapchainKHR swapchain;
    VkImage images[8];
    VkCommandPool pool;
    VkCommandBuffer cb;
    VkSemaphore acquired, done;
    VkBool32 supported = VK_FALSE;
    DWORD start;

    if (!vk) { printf("vk-clear: no vulkan-1.dll\n"); return 1; }
    pvkGetInstanceProcAddr = (void *)GetProcAddress(vk, "vkGetInstanceProcAddr");
#define LOAD(name) if (!(p##name = (void *)GetProcAddress(vk, #name))) { printf("vk-clear: no %s\n", #name); return 1; }
    LOAD(vkCreateInstance) LOAD(vkEnumeratePhysicalDevices) LOAD(vkGetPhysicalDeviceQueueFamilyProperties)
    LOAD(vkGetPhysicalDeviceSurfaceSupportKHR) LOAD(vkCreateDevice) LOAD(vkGetDeviceQueue)
    LOAD(vkCreateWin32SurfaceKHR) LOAD(vkGetPhysicalDeviceSurfaceCapabilitiesKHR)
    LOAD(vkGetPhysicalDeviceSurfaceFormatsKHR) LOAD(vkCreateSwapchainKHR) LOAD(vkGetSwapchainImagesKHR)
    LOAD(vkAcquireNextImageKHR) LOAD(vkQueuePresentKHR) LOAD(vkCreateCommandPool)
    LOAD(vkAllocateCommandBuffers) LOAD(vkBeginCommandBuffer) LOAD(vkEndCommandBuffer)
    LOAD(vkCmdPipelineBarrier) LOAD(vkCmdClearColorImage) LOAD(vkQueueSubmit) LOAD(vkQueueWaitIdle)
    LOAD(vkCreateSemaphore) LOAD(vkResetCommandBuffer) LOAD(vkDeviceWaitIdle)
    LOAD(vkDestroySwapchainKHR) LOAD(vkDestroySurfaceKHR) LOAD(vkDestroyDevice) LOAD(vkDestroyInstance)
    LOAD(vkDestroySemaphore) LOAD(vkDestroyCommandPool)

    wc.lpfnWndProc = wndproc;
    wc.hInstance = GetModuleHandleA(NULL);
    wc.hCursor = LoadCursorA(NULL, (LPCSTR)IDC_ARROW);
    wc.lpszClassName = "vk-clear";
    RegisterClassA(&wc);
    hwnd = CreateWindowA("vk-clear", "vk-clear", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 100, 100, 400, 300,
                         NULL, NULL, wc.hInstance, NULL);

    {
        const char *exts[] = { "VK_KHR_surface", "VK_KHR_win32_surface" };
        VkApplicationInfo app = { VK_STRUCTURE_TYPE_APPLICATION_INFO };
        VkInstanceCreateInfo ci = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO };
        app.apiVersion = VK_API_VERSION_1_0;
        ci.pApplicationInfo = &app;
        ci.enabledExtensionCount = 2;
        ci.ppEnabledExtensionNames = exts;
        CHECK(pvkCreateInstance(&ci, NULL, &instance));
    }
    {
        VkWin32SurfaceCreateInfoKHR ci = { VK_STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR };
        ci.hinstance = wc.hInstance;
        ci.hwnd = hwnd;
        CHECK(pvkCreateWin32SurfaceKHR(instance, &ci, NULL, &surface));
    }
    CHECK(pvkEnumeratePhysicalDevices(instance, &nphys, phys));
    if (!nphys) { printf("vk-clear: no GPU\n"); return 1; }
    {
        VkQueueFamilyProperties props[16];
        uint32_t n = 16;
        pvkGetPhysicalDeviceQueueFamilyProperties(phys[0], &n, props);
        for (qf = 0; qf < n; qf++)
        {
            pvkGetPhysicalDeviceSurfaceSupportKHR(phys[0], qf, surface, &supported);
            if (supported && (props[qf].queueFlags & VK_QUEUE_GRAPHICS_BIT)) break;
        }
        if (qf == n) { printf("vk-clear: no queue family presents\n"); return 1; }
    }
    {
        const char *exts[] = { "VK_KHR_swapchain" };
        float prio = 1;
        VkDeviceQueueCreateInfo qi = { VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO };
        VkDeviceCreateInfo ci = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO };
        qi.queueFamilyIndex = qf;
        qi.queueCount = 1;
        qi.pQueuePriorities = &prio;
        ci.queueCreateInfoCount = 1;
        ci.pQueueCreateInfos = &qi;
        ci.enabledExtensionCount = 1;
        ci.ppEnabledExtensionNames = exts;
        CHECK(pvkCreateDevice(phys[0], &ci, NULL, &device));
    }
    pvkGetDeviceQueue(device, qf, 0, &queue);
    CHECK(pvkGetPhysicalDeviceSurfaceCapabilitiesKHR(phys[0], surface, &caps));
    pvkGetPhysicalDeviceSurfaceFormatsKHR(phys[0], surface, &nfmt, &fmt);
    {
        VkSwapchainCreateInfoKHR ci = { VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR };
        ci.surface = surface;
        ci.minImageCount = caps.minImageCount < 2 ? 2 : caps.minImageCount;
        ci.imageFormat = fmt.format;
        ci.imageColorSpace = fmt.colorSpace;
        ci.imageExtent = caps.currentExtent;
        if (ci.imageExtent.width == 0xffffffff) { ci.imageExtent.width = 400; ci.imageExtent.height = 300; }
        ci.imageArrayLayers = 1;
        ci.imageUsage = VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
        ci.preTransform = caps.currentTransform;
        ci.compositeAlpha = VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
        ci.presentMode = VK_PRESENT_MODE_FIFO_KHR;
        ci.clipped = VK_TRUE;
        CHECK(pvkCreateSwapchainKHR(device, &ci, NULL, &swapchain));
        printf("vk-clear: swap chain %ux%u, format %d\n", ci.imageExtent.width, ci.imageExtent.height, fmt.format);
    }
    CHECK(pvkGetSwapchainImagesKHR(device, swapchain, &nimages, images));
    {
        VkCommandPoolCreateInfo pi = { VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO };
        VkCommandBufferAllocateInfo ai = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO };
        VkSemaphoreCreateInfo si = { VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
        pi.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
        pi.queueFamilyIndex = qf;
        CHECK(pvkCreateCommandPool(device, &pi, NULL, &pool));
        ai.commandPool = pool;
        ai.commandBufferCount = 1;
        CHECK(pvkAllocateCommandBuffers(device, &ai, &cb));
        CHECK(pvkCreateSemaphore(device, &si, NULL, &acquired));
        CHECK(pvkCreateSemaphore(device, &si, NULL, &done));
    }
    fflush(stdout);

    start = GetTickCount();
    while (!closed && GetTickCount() - start < seconds * 1000)
    {
        MSG msg;
        VkCommandBufferBeginInfo bi = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO };
        VkImageSubresourceRange range = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
        VkPipelineStageFlags stage = VK_PIPELINE_STAGE_TRANSFER_BIT;
        VkSubmitInfo submit = { VK_STRUCTURE_TYPE_SUBMIT_INFO };
        VkPresentInfoKHR present = { VK_STRUCTURE_TYPE_PRESENT_INFO_KHR };
        VkResult r;

        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        r = pvkAcquireNextImageKHR(device, swapchain, 1000000000ull, acquired, VK_NULL_HANDLE, &i);
        if (r != VK_SUCCESS && r != VK_SUBOPTIMAL_KHR) { printf("vk-clear: acquire failed: %d\n", r); break; }
        pvkResetCommandBuffer(cb, 0);
        pvkBeginCommandBuffer(cb, &bi);
        barrier(cb, images[i], VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
        pvkCmdClearColorImage(cb, images[i], VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &colour, 1, &range);
        barrier(cb, images[i], VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_PRESENT_SRC_KHR);
        pvkEndCommandBuffer(cb);
        submit.waitSemaphoreCount = 1;
        submit.pWaitSemaphores = &acquired;
        submit.pWaitDstStageMask = &stage;
        submit.commandBufferCount = 1;
        submit.pCommandBuffers = &cb;
        submit.signalSemaphoreCount = 1;
        submit.pSignalSemaphores = &done;
        pvkQueueSubmit(queue, 1, &submit, VK_NULL_HANDLE);
        present.waitSemaphoreCount = 1;
        present.pWaitSemaphores = &done;
        present.swapchainCount = 1;
        present.pSwapchains = &swapchain;
        present.pImageIndices = &i;
        r = pvkQueuePresentKHR(queue, &present);
        if (r != VK_SUCCESS && r != VK_SUBOPTIMAL_KHR) { printf("vk-clear: present failed: %d\n", r); break; }
        pvkQueueWaitIdle(queue);
        frames++;
    }
    pvkDeviceWaitIdle(device);
    printf("vk-clear: %u frames presented in %.1f s\n", frames, (GetTickCount() - start) / 1000.0);
    pvkDestroySemaphore(device, acquired, NULL);
    pvkDestroySemaphore(device, done, NULL);
    pvkDestroyCommandPool(device, pool, NULL);
    pvkDestroySwapchainKHR(device, swapchain, NULL);
    pvkDestroySurfaceKHR(instance, surface, NULL);
    pvkDestroyDevice(device, NULL);
    pvkDestroyInstance(instance, NULL);
    DestroyWindow(hwnd);
    printf("vk-clear: cleaned up\n");
    return 0;
}
