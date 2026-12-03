/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: aarch64 x86_64 i686
 * Needs: dxmt
 * Timeout: 90
 * Libs: -ld3d11 -ldxguid
 * Wrapper: tree-env WINEDLLPATH_DXMT=lib/dxmt
 * Guards: winemetal-stub winemac-export-macdrv-functions
 *
 * The DXMT the build bundles, turned on as a launcher does
 * (WINEDLLPATH_DXMT=<build>/lib/dxmt): a Direct3D 11 device and swap chain
 * on a window, cleared to a colour and presented, and the back buffer read
 * back. DXMT's d3d11.dll and dxgi.dll need winemetal.dll's stub in the
 * prefix (winemetal-stub) and present through winemac.so's macdrv_functions
 * (winemac-export-macdrv-functions); its Unix half (winemetal.so) needs
 * Metal, so the test needs a GUI session.
 *
 * Passes when DXMT's d3d11.dll is the one loaded (winemetal.dll, which it
 * imports and Wine's doesn't, is loaded too; a DLL found on a WINEDLLPATH
 * reports a system32 path, so the path doesn't tell), the device is created, 30
 * presents succeed and the back buffer holds the clear colour. Runs as
 * native arm64, as ARM64EC (x86_64 under FEX, through the same ARM64X
 * DLLs) and as 32-bit (lib/dxmt/i386-windows).
 */

#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdio.h>

int main(void)
{
    WNDCLASSA wc = {0};
    HWND hwnd;
    DXGI_SWAP_CHAIN_DESC sd = {0};
    IDXGISwapChain *sc = NULL;
    ID3D11Device *dev = NULL;
    ID3D11DeviceContext *ctx = NULL;
    D3D_FEATURE_LEVEL fl = 0;
    ID3D11Texture2D *bb = NULL, *st = NULL;
    ID3D11RenderTargetView *rtv = NULL;
    D3D11_TEXTURE2D_DESC td;
    D3D11_MAPPED_SUBRESOURCE m;
    IDXGIDevice *xd;
    IDXGIAdapter *ad;
    DXGI_ADAPTER_DESC add;
    const float col[4] = {0.0f, 0.5f, 1.0f, 1.0f};
    char path[MAX_PATH] = "?";
    unsigned int pixel;
    HMODULE mod;
    HRESULT hr;
    int i;

    wc.lpfnWndProc = DefWindowProcA;
    wc.hInstance = GetModuleHandleA(NULL);
    wc.lpszClassName = "dxmt-d3d11";
    RegisterClassA(&wc);
    hwnd = CreateWindowA("dxmt-d3d11", "dxmt-d3d11", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                         100, 100, 320, 240, 0, 0, wc.hInstance, 0);

    sd.BufferCount = 2;
    sd.BufferDesc.Width = 320;
    sd.BufferDesc.Height = 240;
    sd.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    sd.OutputWindow = hwnd;
    sd.SampleDesc.Count = 1;
    sd.Windowed = TRUE;
    sd.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    hr = D3D11CreateDeviceAndSwapChain(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0,
                                       D3D11_SDK_VERSION, &sd, &sc, &dev, &fl, &ctx);
    if ((mod = GetModuleHandleA("d3d11.dll")))
        GetModuleFileNameA(mod, path, sizeof(path));
    printf("dxmt-d3d11: d3d11.dll is %s\n", path);
    if (FAILED(hr))
    {
        printf("dxmt-d3d11: D3D11CreateDeviceAndSwapChain failed (%#lx)\ndxmt-d3d11: FAILED\n", hr);
        return 1;
    }
    if (SUCCEEDED(ID3D11Device_QueryInterface(dev, &IID_IDXGIDevice, (void **)&xd)) &&
        SUCCEEDED(IDXGIDevice_GetAdapter(xd, &ad)) && SUCCEEDED(IDXGIAdapter_GetDesc(ad, &add)))
        printf("dxmt-d3d11: adapter %ls, feature level %#x\n", add.Description, fl);

    IDXGISwapChain_GetBuffer(sc, 0, &IID_ID3D11Texture2D, (void **)&bb);
    ID3D11Device_CreateRenderTargetView(dev, (ID3D11Resource *)bb, NULL, &rtv);
    for (i = 0; i < 30; i++)
    {
        MSG msg;
        while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) DispatchMessageA(&msg);
        ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, col);
        if (i == 29)
        {
            ID3D11Texture2D_GetDesc(bb, &td);
            td.Usage = D3D11_USAGE_STAGING;
            td.BindFlags = 0;
            td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
            td.MiscFlags = 0;
            ID3D11Device_CreateTexture2D(dev, &td, NULL, &st);
            ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)st, (ID3D11Resource *)bb);
        }
        if (FAILED(hr = IDXGISwapChain_Present(sc, 1, 0)))
        {
            printf("dxmt-d3d11: Present %d failed (%#lx)\ndxmt-d3d11: FAILED\n", i, hr);
            return 1;
        }
    }
    if (FAILED(hr = ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)st, 0, D3D11_MAP_READ, 0, &m)))
    {
        printf("dxmt-d3d11: Map failed (%#lx)\ndxmt-d3d11: FAILED\n", hr);
        return 1;
    }
    pixel = *(unsigned int *)m.pData;
    printf("dxmt-d3d11: back buffer pixel %08x (clear colour ffff8000)\n", pixel);
    if (!GetModuleHandleA("winemetal.dll"))
    {
        printf("dxmt-d3d11: winemetal.dll isn't loaded: d3d11.dll isn't DXMT's\ndxmt-d3d11: FAILED\n");
        return 1;
    }
    printf("dxmt-d3d11: %s\n", pixel == 0xffff8000 ? "ok" : "FAILED");
    return pixel == 0xffff8000 ? 0 : 1;
}
