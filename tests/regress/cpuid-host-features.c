/* SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * Arch: i686 x86_64
 * Platforms: arm64
 * Needs: fex
 * Timeout: 30
 * Guards: ntdll-macos-id-regs
 * Fails without on: arm64 experiment build of macfixes 11.23 with FEX 2611.1, macOS 27.2.1, M1 Max, 2026-12-03
 *
 * On arm64, an x86 program runs under FEX, which reports the x86 features
 * it can emulate on this CPU. It learns the CPU's features from the arm64
 * ID registers' values that ntdll gives Windows code. On macOS ntdll gave
 * none, so FEX took the CPU for a bare ARMv8.0 one and CPUID reported no
 * SSE4.2, AES, PCLMULQDQ or SHA, which every Apple silicon CPU can provide
 * (CRC32, AES, PMULL, SHA-1 and SHA-256 are in all of them). A program
 * that requires SSE4.2 or AES then refuses to start. The fix fills the
 * registers from macOS's hw.optional.arm.FEAT_* sysctls.
 *
 * Passes when CPUID reports SSE4.2, AES, PCLMULQDQ (leaf 1, ECX bits 20, 25
 * and 1) and SHA (leaf 7, EBX bit 29). Runs as 32-bit (FEX's WoW64 DLL)
 * and 64-bit (its ARM64EC one).
 */

#include <stdio.h>
#include <cpuid.h>

int main(void)
{
    unsigned int a, b, c1 = 0, d, b7 = 0, c7, d7;
    int sse42, aes, pclmul, sha;

    __cpuid(1, a, b, c1, d);
    if (__get_cpuid_max(0, NULL) >= 7)
        __cpuid_count(7, 0, a, b7, c7, d7);
    sse42 = !!(c1 & (1u << 20));
    aes = !!(c1 & (1u << 25));
    pclmul = !!(c1 & (1u << 1));
    sha = !!(b7 & (1u << 29));
    printf("cpuid-host-features: sse4.2 %d aes %d pclmulqdq %d sha %d\n", sse42, aes, pclmul, sha);
    printf("cpuid-host-features: %s\n", sse42 && aes && pclmul && sha ? "ok" : "FAILED");
    return sse42 && aes && pclmul && sha ? 0 : 1;
}
