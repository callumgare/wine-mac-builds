/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686
 * Versions: 11.2[3-9] 11.[3-9]? 1[2-9].* [2-9]?.*
 * Timeout: 30
 * Libs: -luser32 -lgdi32
 * Guards: win32u-noredraw-keep-surface-bits
 * Fails without on: wine-macfixes-11.23-build5, macOS 27.2.1, M1 Max, 2026-12-08
 *
 * A window resized with SWP_NOREDRAW (MoveWindow with FALSE) keeps its
 * pixels on Windows. Wine gives each top-level window a surface rounded up
 * to 128 pixels, and when a resize crossed a multiple of 128 it made a new
 * surface without copying the old one's pixels across (SWP_NOREDRAW empties
 * the valid rects) and, because of SWP_NOREDRAW, nothing was repainted: the
 * window came up white. DK's The Way Things Work makes its pop-ups' drop
 * shadow by shrinking a pop-up 4 pixels and growing it back without redraw;
 * a 388x363 pop-up showed only its shadow.
 *
 * For each size, shows a popup tool window (no activation; gone within a
 * second), fills it blue through GetDC, shrinks it by 4 pixels with redraw
 * and grows it back without, and reads pixels back. Passes when they're
 * still blue: 388x363 and 300x260 cross a multiple of 128, 300x363 doesn't.
 */

#include <windows.h>
#include <stdio.h>

#define NAME "noredraw-resize-bits"

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_PAINT) { PAINTSTRUCT ps; BeginPaint(hwnd, &ps); EndPaint(hwnd, &ps); return 0; }  /* paints nothing */
    if (msg == WM_ERASEBKGND) return 1;
    return DefWindowProcA(hwnd, msg, wp, lp);
}

static void pump(void)
{
    MSG msg;
    while (PeekMessageA(&msg, 0, 0, 0, PM_REMOVE)) DispatchMessageA(&msg);
}

static int try_size(int w, int h)
{
    const COLORREF blue = RGB(0, 0, 255);
    HWND hwnd = CreateWindowExA(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST, NAME, NAME,
                                WS_POPUP | WS_VISIBLE, 100, 100, w, h, 0, 0, GetModuleHandleA(NULL), NULL);
    RECT rect = { 0, 0, w, h };
    COLORREF got[3];
    HBRUSH brush;
    HDC dc;
    int i, failed = 0;

    if (!hwnd) return printf(NAME ": CreateWindowEx failed\n"), 1;
    pump();
    dc = GetDC(hwnd);
    FillRect(dc, &rect, brush = CreateSolidBrush(blue));
    DeleteObject(brush);
    ReleaseDC(hwnd, dc);

    MoveWindow(hwnd, 100, 100, w, h - 4, TRUE);
    MoveWindow(hwnd, 100, 100, w - 4, h - 4, TRUE);
    pump();
    MoveWindow(hwnd, 100, 100, w, h, FALSE);

    dc = GetDC(hwnd);
    got[0] = GetPixel(dc, 10, 10);
    got[1] = GetPixel(dc, (w - 4) / 2, (h - 4) / 2);
    got[2] = GetPixel(dc, w - 20, h - 20);
    ReleaseDC(hwnd, dc);
    DestroyWindow(hwnd);

    for (i = 0; i < 3; i++) failed |= got[i] != blue;
    printf(NAME ": %dx%d after growing back without redraw: %06lx %06lx %06lx%s\n", w, h,
           (unsigned long)got[0], (unsigned long)got[1], (unsigned long)got[2],
           failed ? ", expected ff0000 (blue)" : "");
    return failed;
}

int main(void)
{
    WNDCLASSA wc = { 0 };
    int failed = 0;

    wc.lpfnWndProc = wndproc;
    wc.hInstance = GetModuleHandleA(NULL);
    wc.lpszClassName = NAME;
    RegisterClassA(&wc);

    failed |= try_size(300, 363);
    failed |= try_size(388, 363);
    failed |= try_size(300, 260);
    if (failed) return 1;
    printf(NAME ": the windows kept their pixels; ok\n");
    return 0;
}
