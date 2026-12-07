/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686
 * Versions: 11.2[3-9] 11.[3-9]? 1[2-9].* [2-9]?.*
 * Timeout: 60
 * Libs: -lgdi32
 * Guards: win32u-palette-explicit-entries
 * Fails without on: wine-macfixes-11.23-build4, macOS 27.2.1, M1 Max, 2026-12-07
 *
 * A logical palette entry with PC_EXPLICIT in peFlags names a system palette
 * index in its low word (peRed) instead of giving a colour: the usual way
 * for a 256-colour program to put the 20 static colours in its own palette.
 * Wine took such entries' fields as the colour, so index 7 (light grey)
 * drew as (7,0,0), nearly black, and index 255 (white) as pure red: DK's
 * The Way Things Work drew its skies with red blotches.
 *
 * Selects a palette whose entries 7 and 255 are PC_EXPLICIT into a memory DC
 * with a 32-bit DIB section, then draws with PALETTEINDEX colours and with a
 * DIB_PAL_COLORS bitmap, and reads the pixels back. Passes when they're the
 * static colours: light grey (c0c0c0) and white.
 */

#include <windows.h>
#include <stdio.h>

#define NAME "palette-explicit-entries"

static int check(const char *what, COLORREF got, COLORREF want)
{
    if (got == want) return 0;
    printf(NAME ": %s drew %06lx, expected %06lx\n", what, (unsigned long)got, (unsigned long)want);
    return 1;
}

int main(void)
{
    struct { LOGPALETTE lp; PALETTEENTRY more[255]; } pal = { { 0x300, 256 } };
    struct { BITMAPINFOHEADER h; WORD index[256]; } pal_dib = { { sizeof(BITMAPINFOHEADER), 2, 1, 1, 8, BI_RGB, 0, 0, 0, 256 } };
    BITMAPINFO info = { { sizeof(BITMAPINFOHEADER), 8, 1, 1, 32, BI_RGB } };
    const COLORREF grey = RGB(0xc0, 0xc0, 0xc0), white = RGB(0xff, 0xff, 0xff);
    PALETTEENTRY *e = pal.lp.palPalEntry;
    BYTE bits[4] = { 0, 1 };  /* through the DIB's table: index[0] and index[1] */
    HBITMAP dib;
    HPALETTE hpal;
    HDC dc;
    void *pixels;
    int i, failed = 0;

    /* Entries 7 and 255 refer to the system palette; the rest are a ramp. */
    for (i = 0; i < 256; i++) { e[i].peRed = e[i].peGreen = e[i].peBlue = i / 2; e[i].peFlags = 0; }
    e[7].peRed = 7;     e[7].peGreen = e[7].peBlue = 0;     e[7].peFlags = PC_EXPLICIT;
    e[255].peRed = 255; e[255].peGreen = e[255].peBlue = 0; e[255].peFlags = PC_EXPLICIT;

    if (!(hpal = CreatePalette(&pal.lp))) return printf(NAME ": CreatePalette failed\n"), 1;
    dc = CreateCompatibleDC(NULL);
    if (!(dib = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &pixels, NULL, 0)))
        return printf(NAME ": CreateDIBSection failed\n"), 1;
    SelectObject(dc, dib);
    SelectPalette(dc, hpal, FALSE);
    RealizePalette(dc);

    SetPixel(dc, 0, 0, PALETTEINDEX(7));
    SetPixel(dc, 1, 0, PALETTEINDEX(255));
    failed |= check("PALETTEINDEX(7)", GetPixel(dc, 0, 0), grey);
    failed |= check("PALETTEINDEX(255)", GetPixel(dc, 1, 0), white);

    pal_dib.index[0] = 7;
    pal_dib.index[1] = 255;
    if (!StretchDIBits(dc, 2, 0, 2, 1, 0, 0, 2, 1, bits, (BITMAPINFO *)&pal_dib, DIB_PAL_COLORS, SRCCOPY))
        return printf(NAME ": StretchDIBits failed\n"), 1;
    failed |= check("a DIB_PAL_COLORS pixel of index 7", GetPixel(dc, 2, 0), grey);
    failed |= check("a DIB_PAL_COLORS pixel of index 255", GetPixel(dc, 3, 0), white);

    /* An ordinary entry still gives its own colour. */
    SetPixel(dc, 4, 0, PALETTEINDEX(100));
    failed |= check("PALETTEINDEX(100)", GetPixel(dc, 4, 0), RGB(50, 50, 50));

    if (failed) return 1;
    printf(NAME ": PC_EXPLICIT entries draw as the system palette's colours; ok\n");
    return 0;
}
