/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686 x86_64
 * Platforms: x86_64
 * Timeout: 90
 * Wrapper: mac-thread-fault
 * Guards: ntdll-system-thread-fault-exit
 * Fails without on: wine-macfixes-11.23-quick20261224T012639, macOS 27.2.1, M1 Max, 2026-12-25
 *
 * When a thread that macOS started crashed (one of a framework's own
 * threads), Wine asked its server to end the process. Such a thread has no
 * connection to the server, so the request crashed too, and the process
 * stayed, without the thread and with whatever locks it held: Steam hung on
 * its next free-space query. helpers/mac-thread-fault crashes such a thread
 * in this test's child once the file WMB_FAULT_FILE names exists.
 *
 * Passes when the child is gone within 20 s of that.
 */

#include <windows.h>
#include <stdio.h>

#define NAME "system-thread-fault-exit"
#define EVENT "wmb-system-thread-fault-ready"

int main( int argc, char **argv )
{
    const char *file = getenv( "WMB_FAULT_FILE" );
    char path[MAX_PATH], cmd[MAX_PATH + 16], on[MAX_PATH];
    STARTUPINFOA si = { sizeof(si) };
    PROCESS_INFORMATION pi;
    HANDLE ready, h;
    DWORD begin, code = 0;

    setvbuf( stdout, NULL, _IONBF, 0 );
    if (!file)
    {
        printf( NAME ": skipped: run it through helpers/mac-thread-fault\n" );
        return 77;
    }
    ready = CreateEventA( NULL, TRUE, FALSE, EVENT );
    if (argc > 1)
    {
        SetEvent( ready );
        Sleep( 60000 );
        return 0;
    }

    GetModuleFileNameA( NULL, path, sizeof(path) );
    snprintf( cmd, sizeof(cmd), "\"%s\" child", path );
    if (!CreateProcessA( path, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi ))
    {
        printf( NAME ": FAILED: can't start the child (error %lu)\n", GetLastError() );
        return 1;
    }
    if (WaitForSingleObject( ready, 30000 ))
    {
        printf( NAME ": FAILED: the child didn't start\n" );
        TerminateProcess( pi.hProcess, 1 );
        return 1;
    }
    if (!WaitForSingleObject( pi.hProcess, 1000 ))
    {
        printf( NAME ": FAILED: the child ended before the crash, so this shows nothing\n" );
        return 1;
    }

    snprintf( on, sizeof(on), "Z:%s", file );  /* a Unix path; Wine takes the slashes */
    h = CreateFileA( on, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL );
    if (h == INVALID_HANDLE_VALUE)
    {
        printf( NAME ": FAILED: can't create %s (error %lu)\n", on, GetLastError() );
        TerminateProcess( pi.hProcess, 1 );
        return 1;
    }
    CloseHandle( h );

    begin = GetTickCount();
    if (WaitForSingleObject( pi.hProcess, 20000 ))
    {
        printf( NAME ": FAILED: the process is still there 20 s after its thread crashed\n" );
        TerminateProcess( pi.hProcess, 1 );
        return 1;
    }
    GetExitCodeProcess( pi.hProcess, &code );
    printf( NAME ": the process ended after %lu ms, exit code %#lx\n", GetTickCount() - begin, code );
    return 0;
}
