/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking Harness for `ADR-0089`:
 *   - C Substrate Mechanism Framework closed 4-role & zero-policy contract
 *   - FNV-64 capability manifest fail-closed validation
 *   - Disjoint per-worker slab & per-request wave slice indexing + worker clamp
 *   - Base proof (`rc=0`) + 8 red-team negative mutants (`MUT_1..MUT_8`, `rc=10`).
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#include "kont_substrate_framework.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Closed 4-role & zero-policy law */
    uint32_t rmask = nondet_u32();
    uint32_t pbits = nondet_u32();
    __CPROVER_assume(rmask >= 1u && rmask <= KONT_SUBSTRATE_ROLE_ALLOWED_MASK);
    __CPROVER_assume(pbits == 0u);

    int32_t ok_base = kont_substrate_fw_role_admissible(rmask, pbits);
    assert(ok_base == 1);

    /* Negative probes that MUST be rejected */
    int32_t rej_policy = kont_substrate_fw_role_admissible(rmask, 1u);
#ifdef MUT_1
    rej_policy = 1; /* Red-team: permits C-side policy bits */
#endif
    assert(rej_policy == 0);

    int32_t rej_unknown = kont_substrate_fw_role_admissible(rmask | 0x10u, 0u);
#ifdef MUT_2
    rej_unknown = 1; /* Red-team: permits unknown role bit >= 16 */
#endif
    assert(rej_unknown == 0);

    int32_t rej_empty = kont_substrate_fw_role_admissible(0u, 0u);
#ifdef MUT_3
    rej_empty = 1; /* Red-team: permits empty role mask */
#endif
    assert(rej_empty == 0);

    /* 2. Capability manifest validation & digest custody */
    kont_substrate_framework_caps_t caps;
    caps.magic = KONT_SUBSTRATE_FW_MAGIC;
    caps.abi_version = KONT_SUBSTRATE_FW_ABI_VERSION;
    caps.role_mask = KONT_SUBSTRATE_ROLE_ALLOWED_MASK;
    caps.policy_bits = 0u;
    caps.isa_caps_mask = 0x3FFu;
    caps.pool_threads = 8u;
    caps.k_tile_blks = 16u;
    caps.r_panel_rows = 32u;
    caps.deltanet_col_tile = 16u;
    caps.reserved = 0u;
    caps.digest_fnv64 = kont_substrate_fw_caps_digest(&caps);
    assert(kont_substrate_fw_caps_valid(&caps) == 1);

    kont_substrate_framework_caps_t bad_dig = caps;
    bad_dig.digest_fnv64 ^= 1ULL;
    int32_t dig_res = kont_substrate_fw_caps_valid(&bad_dig);
#ifdef MUT_4
    dig_res = 1; /* Red-team: accepts forged capability digest */
#endif
    assert(dig_res == 0);

    kont_substrate_framework_caps_t bad_thr = caps;
    bad_thr.pool_threads = 0u;
    bad_thr.digest_fnv64 = kont_substrate_fw_caps_digest(&bad_thr);
    int32_t thr_res = kont_substrate_fw_caps_valid(&bad_thr);
#ifdef MUT_5
    thr_res = 1; /* Red-team: permits pool_threads == 0 */
#endif
    assert(thr_res == 0);

    /* 3. Disjoint per-worker slab offsets */
    uint32_t max_w = nondet_u32();
    uint32_t w1 = nondet_u32(), w2 = nondet_u32();
    uint32_t slab_stride = 64u;
    uint32_t o1 = nondet_u32(), o2 = nondet_u32();
    __CPROVER_assume(max_w >= 2u && max_w <= 16u);
    __CPROVER_assume(w1 < max_w && w2 < max_w && w1 != w2);
    __CPROVER_assume(o1 < slab_stride && o2 < slab_stride);

    size_t so1 = kont_substrate_fw_worker_slab_offset(w1, slab_stride) + (size_t)o1;
    size_t so2 = kont_substrate_fw_worker_slab_offset(w2, slab_stride) + (size_t)o2;
#ifdef MUT_6
    so2 = kont_substrate_fw_worker_slab_offset(w1, slab_stride) + (size_t)o1; /* Red-team: aliased worker slab */
#endif
    assert(so1 != so2);
    assert(so1 < (size_t)max_w * (size_t)slab_stride);
    assert(so2 < (size_t)max_w * (size_t)slab_stride);

    /* 4. Disjoint per-request wave output slices & worker clamp */
    uint32_t n_reqs = nondet_u32();
    uint32_t r1 = nondet_u32(), r2 = nondet_u32();
    uint32_t stride = 65u;
    uint32_t e1 = nondet_u32(), e2 = nondet_u32();
    __CPROVER_assume(n_reqs >= 2u && n_reqs <= 64u);
    __CPROVER_assume(r1 < n_reqs && r2 < n_reqs && r1 != r2);
    __CPROVER_assume(e1 < stride && e2 < stride);

    size_t wo1 = kont_substrate_fw_wave_slice_offset(r1, stride, e1);
    size_t wo2 = kont_substrate_fw_wave_slice_offset(r2, stride, e2);
#ifdef MUT_7
    wo2 = kont_substrate_fw_wave_slice_offset(r1, stride, e1); /* Red-team: aliased wave slice */
#endif
    assert(wo1 != wo2);
    assert(wo1 < (size_t)n_reqs * (size_t)stride);

    uint32_t desired = nondet_u32();
    __CPROVER_assume(desired <= 32u);
    uint32_t cw = kont_substrate_fw_clamp_workers(n_reqs, desired, max_w);
#ifdef MUT_8
    cw = max_w + 1u; /* Red-team: over-clamps workers past pool capacity */
#endif
    assert(cw >= 1u);
    assert(cw <= n_reqs);
    assert(cw <= max_w);

    return 0;
}
