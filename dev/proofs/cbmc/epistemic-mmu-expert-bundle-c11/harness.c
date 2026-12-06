/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: -Icsrc/include --bounds-check --signed-overflow-check --unsigned-overflow-check --z3
 * CBMC_MUTANTS: MUTANT_BUNDLE_ALIGN_DOWN MUTANT_BUNDLE_ALIGN_UNALIGNED MUTANT_BUNDLE_SKIP_ADDR_ALIGN MUTANT_BUNDLE_SKIP_LEN_ALIGN MUTANT_BUNDLE_ALLOW_OVERLAP MUTANT_SPSC_OVERFLOW_ALLOW MUTANT_SPSC_ZERO_CAP_ALLOW MUTANT_BUNDLE_UNMAP_WHILE_RUNNING
 *
 * Bit-Accurate C11 Verification Harness (`epistemic-mmu-expert-bundle-c11`):
 * Directly `#include`s production `csrc/include/kont_emmu_expert_bundle.h` and proves:
 *   1. `kont_emmu_bundle_align_up` produces exact OS-page multiples covering payload (`>= payload`, `% page == 0`).
 *   2. `kont_emmu_bundle_is_metal_nocopy_aligned` requires BOTH `addr % page == 0` AND `len % page == 0`.
 *   3. `kont_emmu_bundle_disjoint` rejects any overlapping OS page interval between distinct experts.
 *   4. `kont_emmu_spsc_can_push` strictly enforces `cap > 0` and `head - tail < cap` (zero ring overwrite).
 *   5. `kont_emmu_bundle_unmap_admitted` strictly forbids `munmap` while E-core async worker is running.
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_emmu_expert_bundle.h"

extern uint64_t nondet_u64(void);
extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Page alignment & coverage across dynamic OS page sizes (4 KiB / 16 KiB / 64 KiB) */
    uint32_t page_shift = nondet_u32();
    __CPROVER_assume(page_shift == 12u || page_shift == 14u || page_shift == 16u);
    uint64_t page_bytes = UINT64_C(1) << page_shift;

    uint64_t payload = nondet_u64();
    __CPROVER_assume(payload > 0u && payload <= (UINT64_C(1) << 28));
    uint64_t aligned = kont_emmu_bundle_align_up(payload, page_bytes);
    assert(aligned >= payload);
    assert((aligned % page_bytes) == 0u);
    assert(aligned < payload + page_bytes);

    /* 2. Exact Metal zero-copy page alignment predicate */
    uint64_t addr = nondet_u64();
    uint64_t len  = nondet_u64();
    __CPROVER_assume(addr <= (UINT64_C(1) << 36));
    __CPROVER_assume(len <= (UINT64_C(1) << 28));
    int metal_ok = kont_emmu_bundle_is_metal_nocopy_aligned(addr, len, page_bytes);
    if (metal_ok) {
        assert(len > 0u);
        assert((addr % page_bytes) == 0u);
        assert((len % page_bytes) == 0u);
    }

    /* 3. Strict cross-expert page disjointness */
    uint64_t off_a = nondet_u64();
    uint64_t len_a = nondet_u64();
    uint64_t off_b = nondet_u64();
    uint64_t len_b = nondet_u64();
    __CPROVER_assume(off_a <= (UINT64_C(1) << 32) && len_a > 0u && len_a <= (UINT64_C(1) << 24));
    __CPROVER_assume(off_b <= (UINT64_C(1) << 32) && len_b > 0u && len_b <= (UINT64_C(1) << 24));
    int disj = kont_emmu_bundle_disjoint(off_a, len_a, off_b, len_b);
    if (disj) {
        assert((off_a + len_a <= off_b) || (off_b + len_b <= off_a));
    }

    /* 4. Wait-free SPSC ring boundedness (zero overflow, zero zero-cap admission) */
    uint64_t head = nondet_u64();
    uint64_t tail = nondet_u64();
    uint32_t cap  = nondet_u32();
    __CPROVER_assume(head <= (UINT64_C(1) << 40) && tail <= (UINT64_C(1) << 40));
    __CPROVER_assume(cap <= 4096u);
    int push_ok = kont_emmu_spsc_can_push(head, tail, cap);
    if (push_ok) {
        assert(cap > 0u);
        assert(head >= tail);
        assert((head - tail) < (uint64_t)cap);
        assert(((head + 1u) - tail) <= (uint64_t)cap);
    }

    /* 5. Clean worker-join-before-munmap UAF guard */
    uint32_t worker_running = nondet_u32() & 1u;
    int unmap_ok = kont_emmu_bundle_unmap_admitted(worker_running);
    if (unmap_ok) {
        assert(worker_running == 0u);
    }

    return 0;
}
