/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: aarch64 x86_64 i686
 * Needs: dxmt
 * Timeout: 90
 * Libs: -ld3d11 -ld3dcompiler -ldxguid
 * Wrapper: needs-real-gpu tree-env WINEDLLPATH_DXMT=lib/dxmt
 * Guards: winemetal-stub winemac-export-macdrv-functions
 *
 * The DXMT the build bundles, turned on as a launcher does
 * (WINEDLLPATH_DXMT=<build>/lib/dxmt): a Direct3D 11 device and swap chain
 * on a window, cleared and presented 30 times, then a triangle covering the
 * window drawn with a vertex and a pixel shader (HLSL compiled here with
 * D3DCompile, so DXMT's airconv translates real shader bytecode to Metal),
 * and the back buffer read back. DXMT's d3d11.dll and dxgi.dll need
 * winemetal.dll's stub in the prefix (winemetal-stub) and present through
 * winemac.so's macdrv_functions (winemac-export-macdrv-functions); its Unix
 * half (winemetal.so) needs Metal, so the test needs a GUI session, and a
 * real GPU (needs-real-gpu: in VMs it runs on the host afterwards).
 *
 * Passes when DXMT's d3d11.dll is the one loaded (winemetal.dll, which it
 * imports and Wine's doesn't, is loaded too; a DLL found on a WINEDLLPATH
 * reports a system32 path, so the path doesn't tell), the device is
 * created, the presents succeed, the back buffer holds the clear colour
 * after the clears and the pixel shader's colour after the draw. Runs as
 * native arm64, as ARM64EC (x86_64 under FEX, through the same ARM64X
 * DLLs) and as 32-bit (lib/dxmt/i386-windows).
 */

#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <dxgi.h>
#include <stdio.h>

static const char shaders[] =
    "float4 vs(uint id : SV_VertexID) : SV_Position\n"
    "{\n"
    "    float2 p = float2((id << 1) & 2, id & 2);\n"
    "    return float4(p * float2(2, -2) + float2(-1, 1), 0, 1);\n"
    "}\n"
    "float4 ps() : SV_Target { return float4(1.0, 0.25, 0.0, 1.0); }\n";

static ID3D11Device *dev;
static ID3D11DeviceContext *ctx;

/* The back buffer's first pixel, through a staging copy. */
static int read_pixel(ID3D11Texture2D *bb, unsigned int *pixel)
{
    D3D11_TEXTURE2D_DESC td;
    D3D11_MAPPED_SUBRESOURCE m;
    ID3D11Texture2D *st;
    HRESULT hr;

    ID3D11Texture2D_GetDesc(bb, &td);
    td.Usage = D3D11_USAGE_STAGING;
    td.BindFlags = 0;
    td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    td.MiscFlags = 0;
    if (FAILED(hr = ID3D11Device_CreateTexture2D(dev, &td, NULL, &st)))
    {
        printf("dxmt-d3d11: CreateTexture2D failed (%#lx)\n", hr);
        return 0;
    }
    ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)st, (ID3D11Resource *)bb);
    if (FAILED(hr = ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)st, 0, D3D11_MAP_READ, 0, &m)))
    {
        printf("dxmt-d3d11: Map failed (%#lx)\n", hr);
        return 0;
    }
    *pixel = *(unsigned int *)m.pData;
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)st, 0);
    ID3D11Texture2D_Release(st);
    return 1;
}

static ID3DBlob *compile(const char *entry, const char *target)
{
    ID3DBlob *code = NULL, *errors = NULL;
    HRESULT hr = D3DCompile(shaders, sizeof(shaders) - 1, "dxmt-d3d11", NULL, NULL, entry, target, 0, 0, &code, &errors);

    if (FAILED(hr))
        printf("dxmt-d3d11: D3DCompile %s failed (%#lx): %s\n", entry, hr,
               errors ? (const char *)ID3D10Blob_GetBufferPointer(errors) : "");
    return code;
}

int main(void)
{
    WNDCLASSA wc = {0};
    HWND hwnd;
    DXGI_SWAP_CHAIN_DESC sd = {0};
    IDXGISwapChain *sc = NULL;
    D3D_FEATURE_LEVEL fl = 0;
    ID3D11Texture2D *bb = NULL;
    ID3D11RenderTargetView *rtv = NULL;
    ID3D11VertexShader *vs = NULL;
    ID3D11PixelShader *ps = NULL;
    ID3DBlob *vsc, *psc;
    D3D11_VIEWPORT vp = {0, 0, 320, 240, 0, 1};
    IDXGIDevice *xd;
    IDXGIAdapter *ad;
    DXGI_ADAPTER_DESC add;
    const float col[4] = {0.0f, 0.5f, 1.0f, 1.0f};
    char path[MAX_PATH] = "?";
    unsigned int cleared = 0, drawn = 0;
    HMODULE mod;
    HRESULT hr;
    int i, ok;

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
    if (!GetModuleHandleA("winemetal.dll"))
    {
        printf("dxmt-d3d11: winemetal.dll isn't loaded: d3d11.dll isn't DXMT's\ndxmt-d3d11: FAILED\n");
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
        if (i == 29 && !read_pixel(bb, &cleared))
        {
            printf("dxmt-d3d11: FAILED\n");
            return 1;
        }
        if (FAILED(hr = IDXGISwapChain_Present(sc, 1, 0)))
        {
            printf("dxmt-d3d11: Present %d failed (%#lx)\ndxmt-d3d11: FAILED\n", i, hr);
            return 1;
        }
    }
    printf("dxmt-d3d11: after clearing, pixel %08x (clear colour ffff8000)\n", cleared);

    if (!(vsc = compile("vs", "vs_4_0")) || !(psc = compile("ps", "ps_4_0")))
    {
        printf("dxmt-d3d11: FAILED\n");
        return 1;
    }
    if (FAILED(hr = ID3D11Device_CreateVertexShader(dev, ID3D10Blob_GetBufferPointer(vsc),
                                                    ID3D10Blob_GetBufferSize(vsc), NULL, &vs)) ||
        FAILED(hr = ID3D11Device_CreatePixelShader(dev, ID3D10Blob_GetBufferPointer(psc),
                                                   ID3D10Blob_GetBufferSize(psc), NULL, &ps)))
    {
        printf("dxmt-d3d11: creating the shaders failed (%#lx)\ndxmt-d3d11: FAILED\n", hr);
        return 1;
    }
    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, col);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, &rtv, NULL);
    ID3D11DeviceContext_RSSetViewports(ctx, 1, &vp);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ID3D11DeviceContext_VSSetShader(ctx, vs, NULL, 0);
    ID3D11DeviceContext_PSSetShader(ctx, ps, NULL, 0);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    if (!read_pixel(bb, &drawn))
    {
        printf("dxmt-d3d11: FAILED\n");
        return 1;
    }
    if (FAILED(hr = IDXGISwapChain_Present(sc, 1, 0)))
    {
        printf("dxmt-d3d11: Present after the draw failed (%#lx)\ndxmt-d3d11: FAILED\n", hr);
        return 1;
    }
    /* 1.0, 0.25, 0.0, 1.0 in R8G8B8A8_UNORM: 0.25 * 255 rounds to 0x40. */
    printf("dxmt-d3d11: after the draw, pixel %08x (shader colour ff0040ff)\n", drawn);
    ok = cleared == 0xffff8000 && drawn == 0xff0040ff;
    printf("dxmt-d3d11: %s\n", ok ? "ok" : "FAILED");
    return !ok;
}
