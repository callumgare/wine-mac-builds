/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686 x86_64
 * Platforms: x86_64
 * Timeout: 300
 * Wrapper: guard-malloc
 * Guards: ntdll-rosetta-keep-unixlibs
 * Fails without on: wine-macfixes-11.23-quick20261223T212323, macOS 27.2.1, M1 Max, 2026-12-24
 *
 * Under Rosetta Wine keeps a DLL's Unix library loaded when the DLL is
 * freed. wineps.so freed its font list on the way out and left the list
 * pointing at it, so loading wineps.drv again wrote to freed memory. Iji,
 * which loads the printer driver more than once at start-up, crashed in 10
 * of 12 launches.
 *
 * Loads and frees wineps.drv four times under Guard Malloc. Passes when it's
 * really unloaded each time and no Unix call faults (helpers/guard-malloc
 * looks for that). The build it failed on had the patch without the reset of
 * wineps's lists; without the patch at all it passes.
 */

#include <windows.h>
#include <stdio.h>

#define NAME "wineps-reload"

/* where Wine installs printer drivers; not on the DLL search path */
#ifdef _WIN64
#define DRIVER "C:\\windows\\system32\\spool\\drivers\\x64\\3\\wineps.drv"
#else
#define DRIVER "C:\\windows\\system32\\spool\\drivers\\w32x86\\3\\wineps.drv"
#endif

int main( void )
{
    int i;

    setvbuf( stdout, NULL, _IONBF, 0 );
    for (i = 1; i <= 4; i++)
    {
        HMODULE mod = LoadLibraryA( DRIVER );

        if (!mod)
        {
            printf( NAME ": FAILED: load %d: error %lu\n", i, GetLastError() );
            return 1;
        }
        FreeLibrary( mod );
        if (GetModuleHandleA( "wineps.drv" ))
        {
            printf( NAME ": FAILED: wineps.drv is still loaded, so this shows nothing\n" );
            return 1;
        }
    }
    printf( NAME ": loaded and freed 4 times\n" );
    return 0;
}
