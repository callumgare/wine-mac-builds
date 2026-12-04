/* A Windows program for testing host mode's view layers through Direct3D 11
 * (DXMT, or DXVK): a 400x300 window whose swap chain is cleared to one
 * colour (0xff0040 by default) and presented with vsync until the window
 * closes or <seconds> pass.
 *
 *   d3d11-clear.exe [seconds [rrggbb]]
 *
 * Prints the adapter's name, the swap chain's size and how many frames it
 * presented, then releases everything.
 *
 * Build: <arch>-w64-mingw32-clang -O1 -o d3d11-clear.exe d3d11-clear.c -ld3d11 -ldxgi -ldxguid
 */
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdio.h>
#include <stdlib.h>

static int closed;

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_CLOSE) { closed = 1; return 0; }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

int main(int argc, char **argv)
{
    double seconds = argc > 1 ? atof(argv[1]) : 10;
    unsigned int rgb = argc > 2 ? strtoul(argv[2], NULL, 16) : 0xff0040;
    float colour[4] = { ((rgb >> 16) & 0xff) / 255.0f, ((rgb >> 8) & 0xff) / 255.0f, (rgb & 0xff) / 255.0f, 1.0f };
    DXGI_SWAP_CHAIN_DESC desc = { 0 };
    ID3D11Device *device;
    ID3D11DeviceContext *context;
    IDXGISwapChain *swapchain;
    ID3D11Texture2D *backbuffer;
    ID3D11RenderTargetView *rtv;
    IDXGIDevice *dxgi_device;
    IDXGIAdapter *adapter;
    DXGI_ADAPTER_DESC adesc;
    WNDCLASSA wc = { 0 };
    D3D_FEATURE_LEVEL level;
    unsigned int frames = 0;
    DWORD start;
    HWND hwnd;
    HRESULT hr;

    setvbuf(stdout, NULL, _IONBF, 0);
    wc.lpfnWndProc = wndproc;
    wc.hInstance = GetModuleHandleA(NULL);
    wc.hCursor = LoadCursorA(NULL, (LPCSTR)IDC_ARROW);
    wc.lpszClassName = "d3d11-clear";
    RegisterClassA(&wc);
    hwnd = CreateWindowA("d3d11-clear", "d3d11-clear", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 100, 100, 400, 300,
                         NULL, NULL, wc.hInstance, NULL);

    desc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    desc.BufferCount = 2;
    desc.OutputWindow = hwnd;
    desc.Windowed = TRUE;
    desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    hr = D3D11CreateDeviceAndSwapChain(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION,
                                       &desc, &swapchain, &device, &level, &context);
    if (FAILED(hr)) { printf("d3d11-clear: D3D11CreateDeviceAndSwapChain failed: %#lx\n", hr); return 1; }

    if (SUCCEEDED(ID3D11Device_QueryInterface(device, &IID_IDXGIDevice, (void **)&dxgi_device)))
    {
        if (SUCCEEDED(IDXGIDevice_GetAdapter(dxgi_device, &adapter)))
        {
            IDXGIAdapter_GetDesc(adapter, &adesc);
            printf("d3d11-clear: adapter %ls, feature level %#x\n", adesc.Description, level);
            IDXGIAdapter_Release(adapter);
        }
        IDXGIDevice_Release(dxgi_device);
    }
    IDXGISwapChain_GetDesc(swapchain, &desc);
    printf("d3d11-clear: swap chain %ux%u\n", desc.BufferDesc.Width, desc.BufferDesc.Height);

    hr = IDXGISwapChain_GetBuffer(swapchain, 0, &IID_ID3D11Texture2D, (void **)&backbuffer);
    if (FAILED(hr)) { printf("d3d11-clear: GetBuffer failed: %#lx\n", hr); return 1; }
    hr = ID3D11Device_CreateRenderTargetView(device, (ID3D11Resource *)backbuffer, NULL, &rtv);
    if (FAILED(hr)) { printf("d3d11-clear: CreateRenderTargetView failed: %#lx\n", hr); return 1; }

    start = GetTickCount();
    while (!closed && GetTickCount() - start < seconds * 1000)
    {
        MSG msg;
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
        ID3D11DeviceContext_OMSetRenderTargets(context, 1, &rtv, NULL);
        ID3D11DeviceContext_ClearRenderTargetView(context, rtv, colour);
        hr = IDXGISwapChain_Present(swapchain, 1, 0);
        if (FAILED(hr)) { printf("d3d11-clear: Present failed: %#lx\n", hr); break; }
        frames++;
    }
    printf("d3d11-clear: %u frames presented in %.1f s\n", frames, (GetTickCount() - start) / 1000.0);

    ID3D11RenderTargetView_Release(rtv);
    ID3D11Texture2D_Release(backbuffer);
    IDXGISwapChain_Release(swapchain);
    ID3D11DeviceContext_Release(context);
    ID3D11Device_Release(device);
    DestroyWindow(hwnd);
    printf("d3d11-clear: cleaned up\n");
    return 0;
}
