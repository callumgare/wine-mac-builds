/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: x86_64
 * Versions: 11.23
 * Timeout: 120
 * Guards: ntdll-rosetta-fault-at-signal-delivery
 * Fails without on: wine-macfixes-11.23 quick build (view_layer test), macOS 27.2, M1 Max, 2026-12-04
 *
 * A storm of handled access violations, as Mono's null checks make them:
 * a vectored handler sees each read of NULL, moves Rip past the faulting
 * instruction and returns EXCEPTION_CONTINUE_EXECUTION. Key Fairy (Unity
 * 2021.3, Mono) throws a NullReferenceException a frame this way while a
 * game controller is connected, a few hundred a second, and under Rosetta
 * Wine killed its main thread after a while ("nested exception on signal
 * stack", addr _sigtramp, sp at the top of the signal stack): Rosetta
 * delivered the fault on top of the suspend's SIGUSR1 frame. Faults alone
 * and suspends alone don't do it.
 *
 * The main thread faults in a loop for <seconds> (default 30) while a
 * second thread suspends it, reads its context and resumes it (as Mono's
 * garbage collector does) and others run. Passes if every fault reached
 * the handler and the main thread is still running at the end.
 */

#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

#define NAME "veh-null-storm"

static volatile LONG stop, handled;
extern char fault_insn[], fault_resume[];

static LONG CALLBACK handler(EXCEPTION_POINTERS *ep)
{
    if (ep->ExceptionRecord->ExceptionCode == EXCEPTION_ACCESS_VIOLATION &&
        ep->ContextRecord->Rip == (DWORD64)fault_insn)
    {
        ep->ContextRecord->Rip = (DWORD64)fault_resume;
        InterlockedIncrement(&handled);
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

static void __attribute__((noinline)) fault_once(void)  /* its labels must exist once */
{
    __asm__ volatile( "xorl %%eax, %%eax\n\t"
                      ".globl fault_insn\n"
                      "fault_insn:\n\t"
                      "movl (%%rax), %%eax\n\t"
                      ".globl fault_resume\n"
                      "fault_resume:\n\t"
                      ::: "rax", "memory" );
}

static DWORD WINAPI suspender(void *arg)
{
    HANDLE thread = arg;
    CONTEXT ctx;
    unsigned int n = 0;

    while (!stop)
    {
        if (SuspendThread(thread) == (DWORD)-1) break;
        ctx.ContextFlags = CONTEXT_FULL;
        GetThreadContext(thread, &ctx);
        ResumeThread(thread);
        n++;
        Sleep(2);
    }
    printf(NAME ": %u suspends\n", n);
    return 0;
}

static DWORD WINAPI busy(void *arg)
{
    volatile unsigned int x = 0;
    while (!stop) { x++; if (!(x & 0xffff)) Sleep(0); }
    return 0;
}

int main(int argc, char **argv)
{
    double seconds = argc > 1 ? atof(argv[1]) : 30;
    HANDLE self, threads[4];
    LONG faults = 0;
    DWORD start;
    int i;

    setvbuf(stdout, NULL, _IONBF, 0);
    AddVectoredExceptionHandler(1, handler);
    DuplicateHandle(GetCurrentProcess(), GetCurrentThread(), GetCurrentProcess(), &self, 0, FALSE,
                    DUPLICATE_SAME_ACCESS);
    threads[0] = CreateThread(NULL, 0, suspender, self, 0, NULL);
    for (i = 1; i < 4; i++) threads[i] = CreateThread(NULL, 0, busy, NULL, 0, NULL);

    start = GetTickCount();
    while (GetTickCount() - start < seconds * 1000)
    {
        fault_once();
        faults++;
        if (!(faults % 100000)) printf(NAME ": %ld faults handled\n", faults);
    }
    stop = 1;
    WaitForMultipleObjects(4, threads, TRUE, 10000);
    printf(NAME ": %ld faults in %.1f s, %ld handled\n", faults, (GetTickCount() - start) / 1000.0, handled);
    if (handled != faults)
    {
        printf(NAME ": FAIL: %ld faults didn't reach the handler\n", faults - handled);
        return 1;
    }
    printf(NAME ": ok\n");
    return 0;
}
