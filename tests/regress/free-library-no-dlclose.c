/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686 x86_64
 * Platforms: x86_64
 * Timeout: 150
 * Libs: -luser32
 * Wrapper: slow-fork
 * Guards: ntdll-rosetta-keep-unixlibs
 * Fails without on: wine-macfixes-11.23-quick20261223T013415, macOS 27.2.1, M1 Max, 2026-12-24
 *
 * Under Rosetta, dlclose() waits until every other thread of the process has
 * stopped. On a busy Mac a thread that gets no CPU time can hold it there for
 * minutes, and Wine called it when a builtin DLL was freed, with its memory
 * and loader locks held: Steam froze when wined3d freed winevulkan.dll. The
 * wait couldn't be produced on demand, so helpers/slow-fork makes dlclose()
 * in this process wait 30 s instead, while the file WMB_SLOW_FORK_FILE
 * names exists: from just before each FreeLibrary to just after it.
 *
 * Loads and frees winevulkan.dll twice, calling into its Unix library each
 * time. Passes when each FreeLibrary really unloads the DLL and takes no
 * longer than 20 s, and the DLL works again after it.
 */

#include <windows.h>
#include <stdio.h>

#define LIMIT_MS 20000
#define NAME "free-library-no-dlclose"

typedef int (WINAPI *enumerate_fn)( const char *layer, UINT *count, void *props );

static char on[MAX_PATH];

static int cycle( int n )
{
    HANDLE h;
    HMODULE mod = LoadLibraryA( "winevulkan.dll" );
    enumerate_fn enumerate;
    DWORD begin, took;
    UINT count = 0;
    int vr = -1;

    if (!mod)
    {
        printf( NAME ": FAILED: load %d: error %lu\n", n, GetLastError() );
        return 0;
    }
    enumerate = (enumerate_fn)(void *)GetProcAddress( mod, "vkEnumerateInstanceExtensionProperties" );
    if (!enumerate || (vr = enumerate( NULL, &count, NULL )) || !count)
    {
        printf( NAME ": FAILED: load %d: its Unix library gave no extensions (VkResult %d)\n", n, vr );
        return 0;
    }
    /* only now, as the Vulkan loader calls dlclose() too */
    h = CreateFileA( on, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL );
    if (h == INVALID_HANDLE_VALUE)
    {
        printf( NAME ": FAILED: can't create %s (error %lu)\n", on, GetLastError() );
        return 0;
    }
    CloseHandle( h );
    begin = GetTickCount();
    FreeLibrary( mod );
    took = GetTickCount() - begin;
    DeleteFileA( on );
    printf( NAME ": load %d: %u extensions, freeing it took %lu ms\n", n, count, took );
    if (GetModuleHandleA( "winevulkan.dll" ))
    {
        printf( NAME ": FAILED: winevulkan.dll is still loaded, so this shows nothing\n" );
        return 0;
    }
    if (took <= LIMIT_MS) return 1;
    printf( NAME ": FAILED: over %d s\n", LIMIT_MS / 1000 );
    return 0;
}

int main( void )
{
    const char *file = getenv( "WMB_SLOW_FORK_FILE" );
    int ok;

    setvbuf( stdout, NULL, _IONBF, 0 );
    if (!file)
    {
        printf( NAME ": skipped: run it through helpers/slow-fork\n" );
        return 77;
    }
    GetDesktopWindow();  /* load the graphics driver, which winevulkan needs */
    snprintf( on, sizeof(on), "Z:%s", file );  /* a Unix path; Wine takes the slashes */

    ok = cycle( 1 );
    ok = cycle( 2 ) && ok;
    return ok ? 0 : 1;
}
