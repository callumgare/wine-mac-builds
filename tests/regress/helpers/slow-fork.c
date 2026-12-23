/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Loaded into every Wine process by helpers/slow-fork. In the process that
 * runs the program WMB_SLOW_FORK_EXE names, with no arguments after it
 * (not its children), once the file WMB_SLOW_FORK_FILE names exists (the
 * test creates it, after the Wine session's own processes have started),
 * fork() waits 30 s before it forks and, under Rosetta, dlclose() before it
 * closes, as they can under Rosetta on a busy Mac while a starved
 * background-QoS thread of the process holds them up. That wait couldn't be
 * produced on demand, so this stands in for it.
 */

#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <dlfcn.h>
#include <sys/sysctl.h>
#include <crt_externs.h>

static int slow, translated;
static const char *file;

static pid_t slow_fork( void )
{
    pid_t pid;

    if (slow && !access( file, F_OK )) sleep( 30 );
    if (!(pid = fork())) slow = 0;  /* only this process, not the child */
    return pid;
}

__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *replacee; } interpose_fork = { (const void *)slow_fork, (const void *)fork };

static int slow_dlclose( void *handle )
{
    if (slow && translated && !access( file, F_OK )) sleep( 30 );
    return dlclose( handle );
}

__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *replacee; } interpose_dlclose = { (const void *)slow_dlclose, (const void *)dlclose };

__attribute__((constructor)) static void init( void )
{
    const char *exe = getenv( "WMB_SLOW_FORK_EXE" ), *arg, *base;
    size_t size = sizeof(translated);

    if (!exe || !(file = getenv( "WMB_SLOW_FORK_FILE" )) || *_NSGetArgc() != 2) return;
    arg = (*_NSGetArgv())[1];
    base = strrchr( arg, '/' );
    if (!base) base = strrchr( arg, '\\' );
    base = base ? base + 1 : arg;
    if (sysctlbyname( "sysctl.proc_translated", &translated, &size, NULL, 0 )) translated = 0;
    slow = !strcasecmp( base, exe );
}
