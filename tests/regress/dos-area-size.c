/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686
 * Versions: 11.2[3-9] 11.[3-9]? 1[2-9].* [2-9]?.*
 * Timeout: 60
 * Guards: ntdll-dos-area-size
 * Fails without on: wine-macfixes-11.23-build4-macos-arm64, macOS 27.2.1, M1 Max, 2026-12-08
 *
 * A 32-bit program reserves the DOS area by calling NtAllocateVirtualMemory
 * with base 1 (otvdm's krnl386 DOSMEM_Init). On macOS page 0 can't be
 * mapped, so Wine's view starts at 0x1000, but Wine returned that base with
 * the requested size, 0x110000: a range ending a page past the area. In an
 * arm64 build the x86 emulator (FEX) acted on that range, faulted at
 * 0x110000, and the program died with a stack overflow in about half the
 * runs (dos-area-alloc, in CI's arm64 build of macfixes 11.23, 2026-12-08).
 *
 * Makes the call and checks that the range returned ends at 0x110000 and is
 * what VirtualQuery reports. Passes when it does, or when the call fails
 * (as Windows refuses a base under 64K).
 */

#include <windows.h>
#include <stdio.h>

#define NAME "dos-area-size"

typedef LONG (WINAPI *nt_allocate_fn)(HANDLE, PVOID *, ULONG_PTR, PSIZE_T, ULONG, ULONG);

int main(void)
{
    nt_allocate_fn nt_allocate = (nt_allocate_fn)GetProcAddress(GetModuleHandleA("ntdll"), "NtAllocateVirtualMemory");
    MEMORY_BASIC_INFORMATION info = { 0 };
    PVOID base = (PVOID)1;
    SIZE_T size = 0x10ffff;
    ULONG_PTR end;
    LONG status;

    if (!nt_allocate) return printf(NAME ": no NtAllocateVirtualMemory\n"), 1;

    status = nt_allocate(GetCurrentProcess(), &base, 0, &size, MEM_RESERVE | MEM_COMMIT, PAGE_NOACCESS);
    printf(NAME ": DOS area call returned %#lx, base %p, size %#lx\n", status, base, (unsigned long)size);
    if (status) return printf(NAME ": the call failed, so there's no range to check; ok\n"), 0;

    end = (ULONG_PTR)base + size;
    if (end != 0x110000)
        return printf(NAME ": the range returned ends at %#lx, expected 0x110000\n", (unsigned long)end), 1;
    if (base && VirtualQuery(base, &info, sizeof(info)) && (ULONG_PTR)info.BaseAddress + info.RegionSize < end)
        return printf(NAME ": VirtualQuery says the region is %p+%#lx, shorter than the range returned\n",
                      info.BaseAddress, (unsigned long)info.RegionSize), 1;
    printf(NAME ": the range returned ends at 0x110000; ok\n");
    return 0;
}
