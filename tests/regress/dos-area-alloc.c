/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686
 * Versions: 11.2[3-9] 11.[3-9]? 1[2-9].* [2-9]?.*
 * Timeout: 60
 * Guards: ntdll-mem-area-end-at-null
 * Fails without on: wine-macfixes-11.23-build4, macOS 27.2.1, M1 Max, 2026-12-07
 *
 * A 32-bit program reserves the DOS area by calling NtAllocateVirtualMemory
 * with base 1 (otvdm's krnl386 DOSMEM_Init, run by every Win16 program under
 * otvdm). On macOS page 0 can't be mapped, so Wine's view starts at 0x1000,
 * and the range it marks in its free areas table starts at 0 after rounding
 * to 64K. Built with clang, Wine took that range's end for the top of the
 * address space, marked all memory allocated, and every allocation without a
 * fixed address failed from then on: otvdm's GlobalAlloc16 failed and the
 * program didn't start (DK's The Way Things Work).
 *
 * Makes the call, then a VirtualAlloc, a top-down VirtualAlloc and a
 * HeapAlloc. Passes when they succeed, whether or not the DOS call did.
 */

#include <windows.h>
#include <stdio.h>

#define NAME "dos-area-alloc"

typedef LONG (WINAPI *nt_allocate_fn)(HANDLE, PVOID *, ULONG_PTR, PSIZE_T, ULONG, ULONG);

int main(void)
{
    nt_allocate_fn nt_allocate = (nt_allocate_fn)GetProcAddress(GetModuleHandleA("ntdll"), "NtAllocateVirtualMemory");
    PVOID base = (PVOID)1;
    SIZE_T size = 0x10ffff;
    LONG status;
    void *p, *q, *h;

    if (!nt_allocate) return printf(NAME ": no NtAllocateVirtualMemory\n"), 1;

    status = nt_allocate(GetCurrentProcess(), &base, 0, &size, MEM_RESERVE | MEM_COMMIT, PAGE_NOACCESS);
    printf(NAME ": DOS area call returned %#lx, base %p, size %#lx\n", status, base, (unsigned long)size);

    p = VirtualAlloc(NULL, 0x10000, MEM_RESERVE, PAGE_READWRITE);
    q = VirtualAlloc(NULL, 0x10000, MEM_RESERVE | MEM_TOP_DOWN, PAGE_READWRITE);
    h = HeapAlloc(GetProcessHeap(), 0, 100000);
    if (!p || !q || !h)
    {
        printf(NAME ": allocations failed after the DOS area call: VirtualAlloc %p, top-down %p, HeapAlloc %p (error %lu)\n",
               p, q, h, GetLastError());
        return 1;
    }
    printf(NAME ": allocations still succeed after the DOS area call; ok\n");
    return 0;
}
