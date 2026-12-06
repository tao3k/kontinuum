/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking Harness for Open-Strata GPU Expert VPT (`REQ-EMMU-28..29`).
 * Directly exercises the single-source C11 predicates in `kont_emmu_gpu_vpt.h`.
 *
 * Red-team mutants (`-DMUTANT=1..8`) inject safety violations and MUST be killed (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_gpu_vpt.h"

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint64_t nondet_u64(void);
extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Span containment & 64-bit overflow prevention */
    uint64_t base_va = nondet_u64();
    uint64_t byte_len = nondet_u64();
    uint32_t active = nondet_u32() & 1u;
    uint64_t slice_va = nondet_u64();
    uint32_t slice_bytes = nondet_u32();

    int ok_span = kont_gpu_vpt_span_contains(base_va, byte_len, active, slice_va, slice_bytes);
#if MUTANT == 1
    /* Mutant 1: Bypass active check */
    ok_span = kont_gpu_vpt_span_contains(base_va, byte_len, 1u, slice_va, slice_bytes);
#elif MUTANT == 2
    /* Mutant 2: Permit zero-byte slice */
    if (active == 1u && byte_len > 0u && slice_bytes == 0u) ok_span = 1;
#elif MUTANT == 3
    /* Mutant 3: Skip slice_va + slice_bytes upper-bound check */
    if (active == 1u && byte_len > 0u && slice_bytes > 0u && slice_va >= base_va) ok_span = 1;
#endif
    if (ok_span) {
        assert(active == 1u);
        assert(byte_len > 0u);
        assert(slice_bytes > 0u);
        assert(base_va <= UINT64_MAX - byte_len);
        assert(slice_va >= base_va);
        assert(slice_va <= UINT64_MAX - (uint64_t)slice_bytes);
        assert(slice_va + (uint64_t)slice_bytes <= base_va + byte_len);
    }

    /* 2. Full 3-tensor PTE stratum validation */
    kont_gpu_stratum_desc_t strata[4];
    for (uint32_t i = 0u; i < 4u; ++i) {
        strata[i].base_gpu_va = (uint64_t)(i + 1u) * 0x10000000ULL;
        strata[i].byte_len = 0x01000000ULL;
        strata[i].retire_epoch = 0ULL;
        strata[i].host_base_ptr = NULL;
        strata[i].metal_buf_opaque = NULL;
        strata[i].active = (i < 3u) ? 1u : 0u;
        strata[i].refcount = 0u;
        strata[i].stratum_kind = i;
        strata[i].flags = 0u;
    }
    kont_gpu_expert_pte_t pte = {0};
    pte.stratum_id = nondet_u32() % 5u;
    pte.gate_gpu_va = nondet_u64();
    pte.up_gpu_va   = nondet_u64();
    pte.down_gpu_va = nondet_u64();
    pte.gate_bytes  = nondet_u32();
    pte.up_bytes    = nondet_u32();
    pte.down_bytes  = nondet_u32();

    int ok_pte = kont_gpu_vpt_pte_valid(&pte, strata, 4u);
#if MUTANT == 4
    /* Mutant 4: Accept PTE pointing at inactive stratum 3 */
    if (pte.stratum_id == 3u) ok_pte = 1;
#endif
    if (ok_pte) {
        assert(pte.stratum_id < 4u);
        assert(strata[pte.stratum_id].active == 1u);
        uint64_t sb = strata[pte.stratum_id].base_gpu_va;
        uint64_t se = sb + strata[pte.stratum_id].byte_len;
        assert(pte.gate_gpu_va >= sb && pte.gate_gpu_va + pte.gate_bytes <= se);
        assert(pte.up_gpu_va   >= sb && pte.up_gpu_va   + pte.up_bytes   <= se);
        assert(pte.down_gpu_va >= sb && pte.down_gpu_va + pte.down_bytes <= se);
    }

    /* 3. Staging bank mutation guard (zero torn PTE reads) */
    uint32_t bank_count = (nondet_u32() % 5u);
    uint32_t active_bank = nondet_u32() % 5u;
    uint32_t staging_bank = nondet_u32() % 5u;
    uint64_t staging_in_flight = nondet_u64();
    uint64_t gpu_safe = nondet_u64();

    int ok_bank = kont_gpu_vpt_bank_mutable(active_bank, staging_bank, bank_count,
                                            staging_in_flight, gpu_safe);
#if MUTANT == 5
    /* Mutant 5: Allow mutating active bank in place */
    if (bank_count >= 2u && bank_count <= 4u && active_bank < bank_count && staging_bank == active_bank)
        ok_bank = 1;
#elif MUTANT == 6
    /* Mutant 6: Ignore GPU QSBR in-flight epoch fence on staging bank */
    if (bank_count >= 2u && bank_count <= 4u && active_bank < bank_count &&
        staging_bank < bank_count && staging_bank != active_bank)
        ok_bank = 1;
#endif
    if (ok_bank) {
        assert(bank_count >= KONT_GPU_VPT_MIN_BANKS && bank_count <= KONT_GPU_VPT_MAX_BANKS);
        assert(active_bank < bank_count && staging_bank < bank_count);
        assert(staging_bank != active_bank);
        assert(staging_in_flight <= gpu_safe);
    }

    /* 4. Stratum QSBR retirement guard (zero GPU use-after-free) */
    uint32_t refs = nondet_u32();
    uint64_t retire_ep = nondet_u64();
    int ok_retire = kont_gpu_vpt_stratum_retirable(refs, retire_ep, gpu_safe);
#if MUTANT == 7
    /* Mutant 7: Retire stratum while live PTE refs remain */
    if (retire_ep <= gpu_safe) ok_retire = 1;
#elif MUTANT == 8
    /* Mutant 8: Retire stratum before GPU QSBR epoch passes */
    if (refs == 0u) ok_retire = 1;
#endif
    if (ok_retire) {
        assert(refs == 0u);
        assert(retire_ep <= gpu_safe);
    }

    /* 5. Overflow-safe flat PTE index */
    uint32_t n_layers = 40u, n_experts = 256u;
    uint32_t l = nondet_u32();
    uint32_t e = nondet_u32();
    uint64_t idx = 0ULL;
    if (kont_gpu_vpt_index(l, e, n_layers, n_experts, &idx)) {
        assert(l < n_layers && e < n_experts);
        assert(idx < (uint64_t)n_layers * (uint64_t)n_experts);
    }

    return 0;
}
