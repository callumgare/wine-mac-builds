/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686
 * Versions: 11.23
 * Timeout: 60
 * Libs: -lgdi32 -luser32 -ladvapi32
 * Guards: gdi32-per-program-color-depth
 * Fails without on: wine-macfixes-11.23-quick20261207T235150, macOS 27.2.1, M1 Max, 2026-12-10
 *
 * An 8-bit Windows screen is always a palette device: RASTERCAPS has
 * RC_PALETTE, SIZEPALETTE is 256 and NUMRESERVED 20. A Director 6
 * projector (I SPY Spooky Mansion) only installs its movies' palettes when
 * RC_PALETTE is set; told 8 bits without it, it draws every screen through
 * its startup palette, in the wrong colours.
 *
 * The program sets AppDefaults\<exe>\Mac Driver\ColorDepth to 8 and to 16
 * in turn and runs a copy of itself each time (gdi32 reads the value once).
 * At 8 the copy wants the palette caps on the screen DC; at 16 it wants
 * none of them, as on Windows. The value is removed afterwards.
 */

#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int check(int depth)
{
    HDC screen = GetDC(NULL);
    int raster = GetDeviceCaps(screen, RASTERCAPS), size = GetDeviceCaps(screen, SIZEPALETTE);
    int reserved = GetDeviceCaps(screen, NUMRESERVED), bits = GetDeviceCaps(screen, BITSPIXEL);
    int ok;

    printf("color-depth-palette-caps: ColorDepth %d: BITSPIXEL %d, RC_PALETTE %s, SIZEPALETTE %d, NUMRESERVED %d\n",
           depth, bits, raster & RC_PALETTE ? "set" : "not set", size, reserved);
    if (depth == 8) ok = bits == 8 && (raster & RC_PALETTE) && size == 256 && reserved == 20;
    else ok = bits == depth && !(raster & RC_PALETTE) && size == 0;
    ReleaseDC(NULL, screen);
    return ok ? 0 : 1;
}

static int run_child(const char *self, int depth)
{
    char cmd[MAX_PATH + 32];
    STARTUPINFOA si = {sizeof(si)};
    PROCESS_INFORMATION pi;
    DWORD code = 1;

    snprintf(cmd, sizeof(cmd), "\"%s\" %d", self, depth);
    if (!CreateProcessA(self, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi))
    {
        printf("color-depth-palette-caps: CreateProcess failed: %lu\n", GetLastError());
        return 1;
    }
    WaitForSingleObject(pi.hProcess, 30000);
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return code;
}

int main(int argc, char **argv)
{
    char self[MAX_PATH], key[MAX_PATH + 64], *name;
    static const int depths[] = {8, 16};
    HKEY hkey;
    int i, fails = 0;

    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc > 1) return check(atoi(argv[1]));

    GetModuleFileNameA(NULL, self, sizeof(self));
    name = strrchr(self, '\\');
    name = name ? name + 1 : self;
    snprintf(key, sizeof(key), "Software\\Wine\\AppDefaults\\%s\\Mac Driver", name);
    if (RegCreateKeyExA(HKEY_CURRENT_USER, key, 0, NULL, 0, KEY_SET_VALUE, NULL, &hkey, NULL))
    {
        printf("color-depth-palette-caps: can't create %s\n", key);
        return 1;
    }
    for (i = 0; i < 2; i++)
    {
        char value[8];
        snprintf(value, sizeof(value), "%d", depths[i]);
        RegSetValueExA(hkey, "ColorDepth", 0, REG_SZ, (BYTE *)value, strlen(value) + 1);
        fails += run_child(self, depths[i]) != 0;
    }
    RegDeleteValueA(hkey, "ColorDepth");
    RegCloseKey(hkey);

    if (fails) printf("color-depth-palette-caps: %d of 2 runs wrong\n", fails);
    else printf("color-depth-palette-caps: ok\n");
    return fails ? 1 : 0;
}
