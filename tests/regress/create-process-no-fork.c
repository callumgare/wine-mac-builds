/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686
 * Timeout: 120
 * Wrapper: slow-fork
 * Guards: ntdll-rosetta-posix-spawn
 *
 * Under Rosetta, fork() waits until every other thread of the process has
 * stopped. A background-QoS thread that the scheduler starves (macOS's own
 * CoreAnalytics and Security dispatch threads, in a CEF program) can hold
 * it there for minutes when every core is busy, and Wine started each new
 * process with fork(): Big Fish's Game Manager froze for 5-15 minutes
 * starting its downloader or installer on a loaded Mac. The wait couldn't
 * be produced on demand (the fix's header says what was tried), so
 * helpers/slow-fork makes fork() in this process wait 30 s instead, from
 * when this creates the file WMB_SLOW_FORK_FILE names.
 *
 * Starts a Windows program (spawn_process) and a Unix one, /usr/bin/true
 * (fork_and_exec), and times each CreateProcess. Passes when neither takes
 * longer than 20 s, that is, when starting a process doesn't fork this one.
 */

#include <windows.h>
#include <stdio.h>
#include <string.h>

#define LIMIT_MS 20000

static int start( const char *what, char *cmd )
{
    STARTUPINFOA si = { sizeof(si) };
    PROCESS_INFORMATION pi;
    DWORD begin = GetTickCount(), took;
    BOOL ok = CreateProcessA( NULL, cmd, NULL, NULL, FALSE, 0, NULL, NULL, &si, &pi );

    took = GetTickCount() - begin;
    if (!ok)
    {
        printf( "create-process-no-fork: FAILED: starting %s: error %lu\n", what, GetLastError() );
        return 0;
    }
    if (pi.hProcess)  /* none for a Unix program */
    {
        WaitForSingleObject( pi.hProcess, 30000 );
        CloseHandle( pi.hProcess );
        CloseHandle( pi.hThread );
    }
    printf( "create-process-no-fork: starting %s took %lu ms\n", what, took );
    if (took <= LIMIT_MS) return 1;
    printf( "create-process-no-fork: FAILED: over %d s\n", LIMIT_MS / 1000 );
    return 0;
}

int main( int argc, char **argv )
{
    char cmd[MAX_PATH + 16], self[MAX_PATH], unix_cmd[] = "Z:\\usr\\bin\\true";
    char on[MAX_PATH];
    const char *file = getenv( "WMB_SLOW_FORK_FILE" );
    HANDLE h;
    int ok;

    if (argc > 1 && !strcmp( argv[1], "child" )) return 0;
    setvbuf( stdout, NULL, _IONBF, 0 );

    if (!file)
    {
        printf( "create-process-no-fork: skipped: run it through helpers/slow-fork\n" );
        return 77;
    }
    snprintf( on, sizeof(on), "Z:%s", file );  /* a Unix path; Wine takes the slashes */
    h = CreateFileA( on, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL );
    if (h == INVALID_HANDLE_VALUE)
    {
        printf( "create-process-no-fork: FAILED: can't create %s (error %lu)\n", on, GetLastError() );
        return 1;
    }
    CloseHandle( h );

    GetModuleFileNameA( NULL, self, sizeof(self) );
    snprintf( cmd, sizeof(cmd), "\"%s\" child", self );
    ok = start( "a Windows program", cmd );
    ok = start( "a Unix program", unix_cmd ) && ok;
    return ok ? 0 : 1;
}
