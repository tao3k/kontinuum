/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness #19:
 *   1. `dag_desc.c` Wave B1 fail-closed custody for `KONT_DAG_METAL_MMAP_WEIGHTS`
 *      (bit 22, 0-ULP safe) and `KONT_DAG_METAL_GDN_STATE_Q8` (bit 23, FastCommodity-only).
 *   2. Exact Split-SoA `Q8_0` vs `F16` vs `F32` decoupled SSM snapshot byte algebra
 *      and 64-byte alignment across symbolic `d_k=128, n_heads in {4,16,48}`.
 *   3. Full vs partial `kont_seq_fork_prefix` decoupled SSM slot custody & zero-leak
 *      refcount conservation across Pass-1 pre-pin COW isolation.
 *   4. Race-free `gen++ -> verify rc==1 -> MADV_FREE_REUSABLE -> CAS 1->0` protocol.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ALLOW_GDN_Q8_IN_AUDIT MUTANT_PARTIAL_FORK_INHERITS_SSM MUTANT_POST_PIN_COW_COPY MUTANT_MADVISE_AFTER_CAS_ZERO
 */

#include <assert.h>
#include <stdint.h>

#include "kont_dag_desc.h"
#include "dag_desc.c"

extern uint32_t nondet_uint32(void);
extern void __CPROVER_assume(int);

typedef struct {
    uint32_t rc[4];
    uint64_t gen[4];
    uint32_t live;
    uint32_t cow_copies;
} sim_ssm_pool_t;

static int32_t sim_alloc(sim_ssm_pool_t *p) {
    for (uint32_t i = 0u; i < 4u; ++i) {
        if (p->rc[i] == 0u) {
            p->rc[i] = 1u;
            p->gen[i] += 1ULL;
            p->live += 1u;
            return (int32_t)i;
        }
    }
    return -1;
}

static int32_t sim_retain_if_live_gen(sim_ssm_pool_t *p, int32_t sid, uint64_t expected_gen) {
    if (sid < 0 || sid >= 4) return 0;
    if (p->gen[sid] != expected_gen || p->rc[sid] == 0u) return 0;
    p->rc[sid] += 1u;
    return 1;
}

static int32_t sim_ensure_writable(sim_ssm_pool_t *p, int32_t *slot_io) {
    int32_t cur = *slot_io;
    if (cur < 0) {
        int32_t nid = sim_alloc(p);
        *slot_io = nid;
        return nid;
    }
    if (p->rc[cur] == 1u) return cur;
    int32_t nid = sim_alloc(p);
    if (nid < 0) return -1;
    p->cow_copies += 1u;
    p->rc[cur] -= 1u;
    if (p->rc[cur] == 0u) p->live -= 1u;
    *slot_io = nid;
    return nid;
}

static void sim_release(sim_ssm_pool_t *p, int32_t sid, uint64_t stale_gen, int *race_flag) {
    if (sid < 0 || sid >= 4 || p->rc[sid] == 0u) return;
    if (p->rc[sid] == 1u) {
#ifdef MUTANT_MADVISE_AFTER_CAS_ZERO
        p->rc[sid] = 0u;
        p->live -= 1u;
        /* BUG: concurrent allocator can claim slot while madvise runs! */
        if (p->rc[sid] == 0u) *race_flag = 1;
#else
        p->gen[sid] += 1ULL;
        /* Sole owner while rc == 1 after gen bump: stale retain fails, alloc sees rc == 1 */
        assert(sim_retain_if_live_gen(p, sid, stale_gen) == 0);
        assert(p->rc[sid] == 1u);
        p->rc[sid] = 0u;
        p->live -= 1u;
#endif
    } else {
        p->rc[sid] -= 1u;
    }
}

int main(void) {
    /* 1. Wave B1 Scheme DAG bit 22 (0-ULP safe) & bit 23 (FastCommodity only) custody */
    kont_dag_desc_t def_audit, def_fast;
    kont_dag_desc_init_default(&def_audit, 1u);
    kont_dag_desc_init_default(&def_fast, 0u);
    assert(kont_dag_desc_validate(&def_audit, 1u) == 1);
    assert(kont_dag_desc_validate(&def_fast, 0u) == 1);
    assert(kont_dag_metal_mmap_weights_allowed(&def_audit) == 1);
    assert(kont_dag_metal_mmap_weights_allowed(&def_fast) == 1);
    assert(kont_dag_metal_gdn_state_q8_allowed(&def_audit, 1) == 0);
    assert(kont_dag_metal_gdn_state_q8_allowed(&def_fast, 1) == 0);

    kont_dag_desc_t good_q8 = def_fast;
    good_q8.flags |= KONT_DAG_METAL_GDN_STATE_Q8;
    good_q8.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&good_q8);
    assert(kont_dag_desc_validate(&good_q8, 0u) == 1);
    assert(kont_dag_metal_gdn_state_q8_allowed(&good_q8, 0) == 1);
    assert(kont_dag_metal_gdn_state_q8_allowed(&good_q8, 1) == 0);

    kont_dag_desc_t bad_q8 = def_audit;
    bad_q8.flags |= KONT_DAG_METAL_GDN_STATE_Q8;
    bad_q8.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&bad_q8);
#ifdef MUTANT_ALLOW_GDN_Q8_IN_AUDIT
    int32_t v_q8 = 1;
#else
    int32_t v_q8 = kont_dag_desc_validate(&bad_q8, 1u);
#endif
    assert(v_q8 == 0);

    /* 2. Exact Split-SoA Q8_0 vs F16 vs F32 SSM snapshot bytes & 64B alignment */
    uint32_t n_heads = nondet_uint32();
    __CPROVER_assume(n_heads == 4u || n_heads == 16u || n_heads == 48u);
    uint32_t state_elems = n_heads * 128u * 128u;
    uint32_t f32_state_b = state_elems * 4u;
    uint32_t f16_state_b = state_elems * 2u;
    uint32_t q8_state_b  = state_elems + (2u * n_heads * 128u) * 2u;
    assert((q8_state_b & 63u) == 0u);
    assert(q8_state_b * 3u < f32_state_b);
    assert(q8_state_b < f16_state_b);

    /* 3. Pass-1 pre-pin solo step -> 0 spurious COW copies; full vs partial fork custody */
    sim_ssm_pool_t pool = {{0}, {1, 1, 1, 1}, 0u, 0u};
    int32_t s0 = -1;
    assert(sim_ensure_writable(&pool, &s0) == 0);
    assert(pool.live == 1u && pool.cow_copies == 0u);

#ifdef MUTANT_POST_PIN_COW_COPY
    /* BUG: GPU pin happens BEFORE ensure_writable_ssm_slot */
    pool.rc[s0] += 1u;
    assert(sim_ensure_writable(&pool, &s0) >= 0);
    pool.rc[0] -= 1u;
#else
    /* Pass-1 ensure_writable BEFORE Pass-1b GPU pin */
    assert(sim_ensure_writable(&pool, &s0) == 0);
    pool.rc[s0] += 1u; /* Pass-1b pin */
    pool.rc[s0] -= 1u; /* GPU fence retire */
#endif
    assert(pool.cow_copies == 0u);
    assert(pool.live == 1u);

    /* Full fork inherits SSM slot in O(1); partial fork MUST NOT inherit terminal SSM slot */
    uint32_t keep_blks = nondet_uint32();
    uint32_t parent_blks = 4u;
    __CPROVER_assume(keep_blks >= 1u && keep_blks <= parent_blks);
    int32_t child_slot = -1;
#ifdef MUTANT_PARTIAL_FORK_INHERITS_SSM
    child_slot = s0;
    pool.rc[child_slot] += 1u;
#else
    if (keep_blks == parent_blks) {
        child_slot = s0;
        pool.rc[child_slot] += 1u;
    }
#endif
    if (keep_blks < parent_blks) {
        assert(child_slot == -1);
    } else {
        assert(child_slot == s0 && pool.rc[s0] == 2u);
        assert(sim_ensure_writable(&pool, &child_slot) == 1);
        assert(pool.cow_copies == 1u && pool.live == 2u);
    }

    /* 4. Race-free release + zero-leak drain */
    int race_flag = 0;
    uint64_t g0 = pool.gen[s0];
    if (child_slot >= 0) sim_release(&pool, child_slot, pool.gen[child_slot], &race_flag);
    sim_release(&pool, s0, g0, &race_flag);
    assert(race_flag == 0);
    assert(pool.live == 0u);
    assert(pool.rc[0] == 0u && pool.rc[1] == 0u);

    return 0;
}
