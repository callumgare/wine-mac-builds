/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * thread-peek <pid> [count] [interval ms]: print where each thread of a
 * Windows process is, without debugging it (a process another one already
 * debugs, as Armadillo's parent debugs its child, can't take a debugger).
 * For each thread: suspend it, read its context, the protection of the page
 * EIP/RIP is on and the code bytes around it, then resume it. With a count,
 * repeats that many times, so a thread stuck in one place shows the same
 * address each time.
 *
 * Build 32-bit for 32-bit targets, 64-bit for 64-bit ones:
 *   i686-w64-mingw32-clang -O1 -o thread-peek.exe thread-peek.c
 * Run in the target's prefix, with the same wineserver:
 *   WINEPREFIX=… wine thread-peek.exe <Windows pid> 5 500
 * Windows pids: wine tasklist.exe, or WINEDEBUG=+process.
 */

#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <stdlib.h>

static const char *prot_name(DWORD p)
{
    switch (p & 0xff)
    {
    case PAGE_NOACCESS: return "NOACCESS";
    case PAGE_READONLY: return "R";
    case PAGE_READWRITE: return "RW";
    case PAGE_WRITECOPY: return "WC";
    case PAGE_EXECUTE: return "X";
    case PAGE_EXECUTE_READ: return "XR";
    case PAGE_EXECUTE_READWRITE: return "XRW";
    case PAGE_EXECUTE_WRITECOPY: return "XWC";
    default: return "?";
    }
}

static void peek(HANDLE proc, DWORD tid)
{
    HANDLE th = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION,
                           FALSE, tid);
    CONTEXT ctx;
    MEMORY_BASIC_INFORMATION mbi;
    unsigned char code[32];
    SIZE_T got = 0;
    ULONG_PTR pc, start;
    DWORD i;

    if (!th) { printf("  tid %lu: OpenThread failed %lu\n", tid, GetLastError()); return; }
    if (SuspendThread(th) == (DWORD)-1)
    {
        printf("  tid %lu: SuspendThread failed %lu\n", tid, GetLastError());
        CloseHandle(th);
        return;
    }
    ctx.ContextFlags = CONTEXT_FULL;
    if (!GetThreadContext(th, &ctx))
    {
        printf("  tid %lu: GetThreadContext failed %lu\n", tid, GetLastError());
        ResumeThread(th);
        CloseHandle(th);
        return;
    }
#ifdef _WIN64
    pc = ctx.Rip;
    printf("  tid %lu: rip %#llx rsp %#llx rax %#llx rcx %#llx rdx %#llx\n", tid,
           (unsigned long long)ctx.Rip, (unsigned long long)ctx.Rsp, (unsigned long long)ctx.Rax,
           (unsigned long long)ctx.Rcx, (unsigned long long)ctx.Rdx);
#else
    pc = ctx.Eip;
    printf("  tid %lu: eip %#lx esp %#lx eax %#lx ebx %#lx ecx %#lx edx %#lx esi %#lx edi %#lx\n",
           tid, ctx.Eip, ctx.Esp, ctx.Eax, ctx.Ebx, ctx.Ecx, ctx.Edx, ctx.Esi, ctx.Edi);
#endif
    if (VirtualQueryEx(proc, (void *)pc, &mbi, sizeof(mbi)))
        printf("    page: base %p size %#lx prot %s (%#lx) alloc %s type %#lx\n", mbi.BaseAddress,
               (unsigned long)mbi.RegionSize, prot_name(mbi.Protect), mbi.Protect,
               prot_name(mbi.AllocationProtect), mbi.Type);
    start = pc - 8;
    if (ReadProcessMemory(proc, (void *)start, code, sizeof(code), &got) || got)
    {
        printf("    code at %#lx:", (unsigned long)start);
        for (i = 0; i < got; i++) printf(i == 8 ? " [%02x" : (i == 9 ? "%02x]" : " %02x"), code[i]);
        printf("\n");
    }
    else printf("    code: ReadProcessMemory failed %lu\n", GetLastError());
    ResumeThread(th);
    CloseHandle(th);
}

int main(int argc, char **argv)
{
    DWORD pid, count, interval, n;
    HANDLE proc;

    if (argc < 2) { printf("usage: thread-peek <pid> [count] [interval ms]\n"); return 2; }
    pid = strtoul(argv[1], NULL, 0);
    count = argc > 2 ? strtoul(argv[2], NULL, 0) : 1;
    interval = argc > 3 ? strtoul(argv[3], NULL, 0) : 500;
    proc = OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, FALSE, pid);
    if (!proc) { printf("OpenProcess(%lu) failed %lu\n", pid, GetLastError()); return 1; }

    for (n = 0; n < count; n++)
    {
        HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
        THREADENTRY32 te = { sizeof(te) };

        printf("pass %lu:\n", n + 1);
        if (snap != INVALID_HANDLE_VALUE && Thread32First(snap, &te))
        {
            do if (te.th32OwnerProcessID == pid) peek(proc, te.th32ThreadID);
            while (Thread32Next(snap, &te));
        }
        if (snap != INVALID_HANDLE_VALUE) CloseHandle(snap);
        fflush(stdout);
        if (n + 1 < count) Sleep(interval);
    }
    CloseHandle(proc);
    return 0;
}
