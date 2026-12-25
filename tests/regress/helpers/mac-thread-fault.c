/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Loaded into every Wine process by helpers/mac-thread-fault. In a process
 * that runs the program WMB_FAULT_EXE names with one argument (the test's
 * child), a thread Wine knows nothing about waits for the file
 * WMB_FAULT_FILE names and then reads an address that isn't mapped, as
 * a thread of one of macOS's own frameworks does when it crashes.
 */

#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <pthread.h>
#include <crt_externs.h>

static const char *file;

static void *fault( void *arg )
{
    while (access( file, F_OK )) usleep( 50000 );
    return (void *)(long)*(volatile int *)0x10;
}

__attribute__((constructor)) static void init( void )
{
    const char *exe = getenv( "WMB_FAULT_EXE" ), *arg, *base;
    pthread_t thread;
    int i;

    if (!exe || !(file = getenv( "WMB_FAULT_FILE" ))) return;
    if ((i = *_NSGetArgc()) < 3) return;
    arg = (*_NSGetArgv())[i - 2];
    base = strrchr( arg, '/' );
    if (strrchr( arg, '\\' ) > base) base = strrchr( arg, '\\' );
    base = base ? base + 1 : arg;
    if (!strcasecmp( base, exe ) && !strcmp( (*_NSGetArgv())[i - 1], "child" ))
        pthread_create( &thread, NULL, fault, NULL );
}
