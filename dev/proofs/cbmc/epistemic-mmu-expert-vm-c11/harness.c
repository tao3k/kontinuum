/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking Harness directly `#include`-ing
 * `csrc/include/kont_emmu_expert_vm.h` (`REQ-EMMU-17..18`):
 *   - Clean build verifies all Expert VM safety contracts (`rc=0`).
 *   - 8 adversarial red-team mutants MUST each be caught (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_expert_vm.h"

uint32_t nondet_u32(void);
uint64_t nondet_u64(void);

int main(void) {
    /* 1. Strict inward page alignment for MADV_DONTNEED (zero neighbor false eviction) */
    uint64_t ps = (nondet_u32() & 1u) ? 16384ULL : 4096ULL;
    uint64_t start = nondet_u64() & 0xFFFFFFULL;
    uint64_t len   = (nondet_u64() & 0xFFFFFULL) + 1ULL;
    uint64_t end   = start + len;
    uint64_t lo    = kont_emmu_vm_inward_lo(start, ps);
    uint64_t hi    = kont_emmu_vm_inward_hi(end, ps);
    assert(lo >= start);
    assert(hi <= end);
    assert((lo % ps) == 0ULL);
    assert((hi % ps) == 0ULL);

    /* 2. Pinned backbone immutability & tri-domain QSBR epoch safety */
    uint32_t is_pinned = nondet_u32() & 1u;
    uint64_t cpu_ep    = nondet_u64() & 0xFFFFULL;
    uint64_t gpu_ep    = nondet_u64() & 0xFFFFULL;
    uint64_t ret_ep    = nondet_u64() & 0xFFFFULL;
    uint32_t aligned   = nondet_u32() & 1u;
    int ev = kont_emmu_vm_evict_admitted(is_pinned, cpu_ep, gpu_ep, ret_ep, aligned);
    if (ev) {
        assert(is_pinned == 0u);
        assert(cpu_ep > ret_ep);
        assert(gpu_ep > ret_ep);
        assert(aligned != 0u);
    }

    /* 3. Physical RSS ceiling conservation on expert admission */
    uint64_t res_before = nondet_u64() & 0xFFFFFFULL;
    uint64_t evicted    = nondet_u64() & 0xFFFFFFULL;
    uint64_t new_bytes  = nondet_u64() & 0xFFFFFFULL;
    uint64_t max_budget = nondet_u64() & 0xFFFFFFULL;
    int adm = kont_emmu_vm_admit_admitted(res_before, evicted, new_bytes, max_budget);
    if (adm) {
        assert(max_budget > 0ULL);
        assert(evicted <= res_before);
        assert((res_before - evicted) + new_bytes <= max_budget);
    }

    return 0;
}
