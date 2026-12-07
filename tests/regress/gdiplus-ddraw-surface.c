/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686
 * Versions: 11.2[3-9] 11.[3-9]? 1[2-9].* [2-9]?.*
 * Timeout: 60
 * Libs: -lgdiplus -lddraw
 * Guards: gdiplus-bitmap-from-ddraw-surface
 * Fails without on: wine-macfixes-11.23-build4, macOS 27.2.1, M1 Max, 2026-12-07
 *
 * GdipCreateBitmapFromDirectDrawSurface was a stub in Wine's gdiplus, so a
 * program calling it aborted ("Call from ... to unimplemented function
 * gdiplus.dll.GdipCreateBitmapFromDirectDrawSurface, aborting"): Nancy
 * Drew: The Creature of Kapu Cave, 48 minutes into a game.
 *
 * Makes a 32-bit and an 8-bit palettized system-memory surface with known
 * pixels, makes bitmaps from them, and reads pixels back. Passes when the
 * colours match.
 */

#include <initguid.h>
#include <windows.h>
#include <ddraw.h>
#include <stdio.h>

#define NAME "gdiplus-ddraw-surface"

typedef struct { UINT32 version; void *callback; BOOL no_thread; BOOL no_codecs; } startup_input;
int WINAPI GdiplusStartup(ULONG_PTR *token, const startup_input *input, void *output);
int WINAPI GdipCreateBitmapFromDirectDrawSurface(IDirectDrawSurface7 *surface, void **bitmap);
int WINAPI GdipBitmapGetPixel(void *bitmap, INT x, INT y, DWORD *color);
int WINAPI GdipGetImageWidth(void *image, UINT *width);
int WINAPI GdipDisposeImage(void *image);

static IDirectDrawSurface7 *make_surface(IDirectDraw7 *ddraw, DWORD bits)
{
    DDSURFACEDESC2 desc = { sizeof(desc) };
    IDirectDrawSurface7 *surface;
    HRESULT hr;

    desc.dwFlags = DDSD_CAPS | DDSD_WIDTH | DDSD_HEIGHT | DDSD_PIXELFORMAT;
    desc.ddsCaps.dwCaps = DDSCAPS_OFFSCREENPLAIN | DDSCAPS_SYSTEMMEMORY;
    desc.dwWidth = 3;
    desc.dwHeight = 2;
    desc.ddpfPixelFormat.dwSize = sizeof(desc.ddpfPixelFormat);
    desc.ddpfPixelFormat.dwFlags = DDPF_RGB | (bits == 8 ? DDPF_PALETTEINDEXED8 : 0);
    desc.ddpfPixelFormat.dwRGBBitCount = bits;
    if (bits == 32)
    {
        desc.ddpfPixelFormat.dwRBitMask = 0xff0000;
        desc.ddpfPixelFormat.dwGBitMask = 0x00ff00;
        desc.ddpfPixelFormat.dwBBitMask = 0x0000ff;
    }
    if (FAILED(hr = IDirectDraw7_CreateSurface(ddraw, &desc, &surface, NULL)))
    {
        printf(NAME ": CreateSurface (%lu bits) failed, hr %#lx\n", bits, hr);
        return NULL;
    }
    return surface;
}

static int fill(IDirectDrawSurface7 *surface, const void *row0, const void *row1, int size)
{
    DDSURFACEDESC2 desc = { sizeof(desc) };

    if (FAILED(IDirectDrawSurface7_Lock(surface, NULL, &desc, DDLOCK_WAIT, NULL))) return 0;
    memcpy(desc.lpSurface, row0, size);
    memcpy((BYTE *)desc.lpSurface + desc.lPitch, row1, size);
    IDirectDrawSurface7_Unlock(surface, NULL);
    return 1;
}

static int check(void *bitmap, const char *what, int x, int y, DWORD want)
{
    DWORD got = 0;
    int status = GdipBitmapGetPixel(bitmap, x, y, &got);

    if (!status && got == want) return 0;
    printf(NAME ": %s pixel (%d,%d) is %08lx (status %d), expected %08lx\n", what, x, y, got, status, want);
    return 1;
}

int main(void)
{
    static const DWORD row32_0[3] = { 0xff0000, 0x00ff00, 0x0000ff }, row32_1[3] = { 0x123456, 0xffffff, 0 };
    static const BYTE row8_0[3] = { 1, 2, 3 }, row8_1[3] = { 0, 3, 1 };
    startup_input input = { 1 };
    PALETTEENTRY entries[256] = { { 0 } };
    IDirectDrawSurface7 *surface32, *surface8;
    IDirectDrawPalette *palette;
    IDirectDraw7 *ddraw;
    ULONG_PTR token;
    void *bitmap;
    UINT width = 0;
    int status, failed = 0;
    HRESULT hr;

    if (GdiplusStartup(&token, &input, NULL)) return printf(NAME ": GdiplusStartup failed\n"), 1;
    if (FAILED(hr = DirectDrawCreateEx(NULL, (void **)&ddraw, &IID_IDirectDraw7, NULL)))
        return printf(NAME ": no DirectDraw (hr %#lx); skipped\n", hr), 77;
    IDirectDraw7_SetCooperativeLevel(ddraw, NULL, DDSCL_NORMAL);

    if (!(surface32 = make_surface(ddraw, 32))) return 1;
    if (!fill(surface32, row32_0, row32_1, sizeof(row32_0))) return printf(NAME ": Lock failed\n"), 1;
    if ((status = GdipCreateBitmapFromDirectDrawSurface(surface32, &bitmap)))
        return printf(NAME ": GdipCreateBitmapFromDirectDrawSurface (32 bits) failed, status %d\n", status), 1;
    GdipGetImageWidth(bitmap, &width);
    if (width != 3) failed |= !!printf(NAME ": the 32-bit bitmap is %u pixels wide, expected 3\n", width);
    failed |= check(bitmap, "32-bit", 0, 0, 0xffff0000);
    failed |= check(bitmap, "32-bit", 2, 0, 0xff0000ff);
    failed |= check(bitmap, "32-bit", 0, 1, 0xff123456);
    failed |= check(bitmap, "32-bit", 1, 1, 0xffffffff);
    GdipDisposeImage(bitmap);

    entries[1].peRed = 0xff;
    entries[2].peGreen = 0x80;
    entries[3].peRed = 0x10; entries[3].peGreen = 0x20; entries[3].peBlue = 0x30;
    if (!(surface8 = make_surface(ddraw, 8))) return 1;
    if (FAILED(hr = IDirectDraw7_CreatePalette(ddraw, DDPCAPS_8BIT | DDPCAPS_ALLOW256, entries, &palette, NULL)))
        return printf(NAME ": CreatePalette failed, hr %#lx\n", hr), 1;
    IDirectDrawSurface7_SetPalette(surface8, palette);
    if (!fill(surface8, row8_0, row8_1, sizeof(row8_0))) return printf(NAME ": Lock failed\n"), 1;
    if ((status = GdipCreateBitmapFromDirectDrawSurface(surface8, &bitmap)))
        return printf(NAME ": GdipCreateBitmapFromDirectDrawSurface (8 bits) failed, status %d\n", status), 1;
    failed |= check(bitmap, "8-bit", 0, 0, 0xffff0000);
    failed |= check(bitmap, "8-bit", 1, 0, 0xff008000);
    failed |= check(bitmap, "8-bit", 1, 1, 0xff102030);
    failed |= check(bitmap, "8-bit", 0, 1, 0xff000000);
    GdipDisposeImage(bitmap);

    if (failed) return 1;
    printf(NAME ": bitmaps made from 32-bit and 8-bit surfaces have their pixels; ok\n");
    return 0;
}
