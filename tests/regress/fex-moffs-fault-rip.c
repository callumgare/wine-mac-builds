/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686
 * Needs: fex
 * Timeout: 30
 * Guards: fex:moffs-fault-rip
 * Fails without on: arm64 experiment build of macfixes 11.23 with FEX 2611.1 unpatched, macOS 27.2.1, M1 Max, 2026-12-04
 *
 * When "mov eax, [moffs32]" (opcode A1, the address as a literal in the
 * instruction) faults under FEX 2611.1, the exception handler is given the
 * address of an earlier instruction, or one partway into it, instead of
 * the faulting one's. A handler that resumes after the faulting
 * instruction, as Wine's own fault handling and many programs' do,
 * continues at the wrong place. FEX restores the precise address only for
 * instructions it marks as touching memory, and it didn't mark this form.
 * Our patch to FEX marks it (components/fex/patches/).
 *
 * Passes when the handler sees EIP at the faulting instruction, and the
 * registers set before it (EBX, ESI, EDI, EBP, ESP) are unchanged both in
 * the handler's context and after resuming 5 bytes on. The address read is
 * 0x10, in the never-mapped first page. 32-bit only: that's FEX's WoW64
 * path, where it was seen.
 */

#include <windows.h>
#include <stdio.h>

static volatile DWORD seen[6], after[5], raised;
DWORD esp_before;
extern char fault[] __asm__("_fault");

static LONG CALLBACK handler(EXCEPTION_POINTERS *ep)
{
    CONTEXT *c = ep->ContextRecord;

    if (ep->ExceptionRecord->ExceptionCode != EXCEPTION_ACCESS_VIOLATION)
        return EXCEPTION_CONTINUE_SEARCH;
    raised++;
    seen[0] = c->Eip; seen[1] = c->Ebx; seen[2] = c->Esi;
    seen[3] = c->Edi; seen[4] = c->Ebp; seen[5] = c->Esp;
    c->Eip = (DWORD)fault + 5;  /* past the 5-byte instruction, wherever EIP said */
    return EXCEPTION_CONTINUE_EXECUTION;
}

int main(void)
{
    static const DWORD want[4] = { 0x11111111, 0x22222222, 0x33333333, 0x44444444 };
    BOOL ok = TRUE;
    int i;

    AddVectoredExceptionHandler(1, handler);
    __asm__ volatile(
        "push %%ebp\n\t push %%ebx\n\t push %%esi\n\t push %%edi\n\t"
        "mov %%esp, _esp_before\n\t"
        "mov $0x11111111, %%ebx\n\t mov $0x22222222, %%esi\n\t"
        "mov $0x33333333, %%edi\n\t mov $0x44444444, %%ebp\n\t"
        "xor %%eax, %%eax\n\t"
        ".globl _fault\n_fault: .byte 0xa1, 0x10, 0, 0, 0\n\t"  /* mov eax, [0x10] */
        "mov %%ebx, _after\n\t mov %%esi, _after+4\n\t mov %%edi, _after+8\n\t"
        "mov %%ebp, _after+12\n\t mov %%esp, _after+16\n\t"
        "pop %%edi\n\t pop %%esi\n\t pop %%ebx\n\t pop %%ebp\n\t"
        ::: "eax", "memory");

    printf("fex-moffs-fault-rip: faulting instruction at %08lx, esp %08lx\n", (DWORD)fault, esp_before);
    printf("fex-moffs-fault-rip: in handler: eip %08lx ebx %08lx esi %08lx edi %08lx ebp %08lx esp %08lx\n",
           seen[0], seen[1], seen[2], seen[3], seen[4], seen[5]);
    printf("fex-moffs-fault-rip: after:      ebx %08lx esi %08lx edi %08lx ebp %08lx esp %08lx\n",
           after[0], after[1], after[2], after[3], after[4]);
    if (raised != 1)
    {
        printf("fex-moffs-fault-rip: %lu access violations, expected 1\n", raised);
        ok = FALSE;
    }
    if (seen[0] != (DWORD)fault)
    {
        printf("fex-moffs-fault-rip: the handler's EIP isn't the faulting instruction's\n");
        ok = FALSE;
    }
    for (i = 0; i < 4; i++)
        if (seen[i + 1] != want[i] || after[i] != want[i]) ok = FALSE;
    if (seen[5] != esp_before || after[4] != esp_before) ok = FALSE;
    printf("fex-moffs-fault-rip: %s\n", ok ? "ok" : "FAILED");
    return ok ? 0 : 1;
}
