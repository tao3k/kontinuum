/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Red-Team Harness for Zero-Allocation Flat-Slab KV History Decoding and
 * Adaptive 64B-Aligned SMP Row-Block Sharding for Skewed MoE Experts.
 *
 * Baseline verification: 0 assertion/overflow/bounds failures.
 * Six red-team mutants (each MUST fail with exit code 10):
 *   -DMUTANT_KV_STRIDE_OVERLAP
 *   -DMUTANT_KV_OUT_OF_BOUNDS
 *   -DMUTANT_NON_MONOTONIC_BLOCK_READ
 *   -DMUTANT_ROW_SHARD_OVERLAP
 *   -DMUTANT_ROW_SHARD_UNCOVERED_TAIL
 *   -DMUTANT_Q2_EORA_MISSING_EPILOGUE
 */

#include <assert.h>
#include <stdint.h>
#include <stdbool.h>

extern uint32_t nondet_u32(void);

static uint32_t kv_slab_index(uint32_t kv_dim, uint32_t idx, uint32_t off) {
#ifdef MUTANT_KV_STRIDE_OVERLAP
    /* Adversarial mutant: undersized stride causes cross-token aliasing. */
    uint32_t stride = (kv_dim > 1u) ? (kv_dim - 1u) : 0u;
    return idx * stride + off;
#else
    return idx * kv_dim + off;
#endif
}

static uint32_t ceil_div_u32(uint32_t a, uint32_t b) {
    return (a + b - 1u) / b;
}

static uint32_t aligned_row_chunk(uint32_t rows, uint32_t n_shards) {
    uint32_t raw = ceil_div_u32(rows, n_shards);
    uint32_t lines = ceil_div_u32(raw, 16u);
#ifdef MUTANT_ROW_SHARD_UNCOVERED_TAIL
    /* Adversarial mutant: truncating lines drops tail rows. */
    if (lines > 1u) lines -= 1u;
#endif
    return lines * 16u;
}

static uint32_t shard_lo(uint32_t rows, uint32_t n_shards, uint32_t s) {
    uint32_t chunk = aligned_row_chunk(rows, n_shards);
    uint32_t lo = s * chunk;
#ifdef MUTANT_ROW_SHARD_OVERLAP
    /* Adversarial mutant: overlapping shard start creates write-write race. */
    if (s > 0u && lo > 0u) lo -= 1u;
#endif
    return (lo < rows) ? lo : rows;
}

static uint32_t shard_hi(uint32_t rows, uint32_t n_shards, uint32_t s) {
    uint32_t chunk = aligned_row_chunk(rows, n_shards);
    uint32_t hi = (s + 1u) * chunk;
    return (hi < rows) ? hi : rows;
}

int main(void) {
    /* 1. Flat KV slab non-aliasing & strict capacity bounds. */
    uint32_t kv_dim = nondet_u32();
    uint32_t t_len  = nondet_u32();
    uint32_t idx1   = nondet_u32();
    uint32_t idx2   = nondet_u32();
    uint32_t off1   = nondet_u32();
    uint32_t off2   = nondet_u32();
    __CPROVER_assume(kv_dim >= 4u && kv_dim <= 32u);
    __CPROVER_assume(t_len >= 2u && t_len <= 16u);
    __CPROVER_assume(idx1 < t_len && idx2 < t_len && idx1 != idx2);
    __CPROVER_assume(off1 < kv_dim && off2 < kv_dim);

    uint32_t cap = t_len * kv_dim;
    uint32_t p1 = kv_slab_index(kv_dim, idx1, off1);
    uint32_t p2 = kv_slab_index(kv_dim, idx2, off2);
    assert(p1 != p2);
#ifdef MUTANT_KV_OUT_OF_BOUNDS
    /* Adversarial mutant: writing past cap_t * kv_dim overflows scratch slab. */
    uint32_t bad_p = kv_slab_index(kv_dim, t_len, 0u);
    assert(bad_p < cap);
#else
    assert(p1 < cap);
    assert(p2 < cap);
#endif

    /* 2. Monotonic KV block scan justifies single-slot last-bid cache. */
    uint32_t tpb = nondet_u32();
    uint32_t t1  = nondet_u32();
    uint32_t t2  = nondet_u32();
    __CPROVER_assume(tpb == 4u || tpb == 8u || tpb == 16u);
    __CPROVER_assume(t1 <= 64u && t2 <= 64u && t1 <= t2);
#ifdef MUTANT_NON_MONOTONIC_BLOCK_READ
    uint32_t b1 = (t1 + tpb) / tpb;
    uint32_t b2 = t2 / tpb;
#else
    uint32_t b1 = t1 / tpb;
    uint32_t b2 = t2 / tpb;
#endif
    assert(b1 <= b2);

    /* 3. Adaptive 64B-aligned SMP row-block partition completeness & disjointness. */
    uint32_t rows = nondet_u32();
    uint32_t n_shards = nondet_u32();
    uint32_t s1 = nondet_u32();
    uint32_t s2 = nondet_u32();
    __CPROVER_assume(rows >= 1u && rows <= 128u);
    __CPROVER_assume(n_shards >= 1u && n_shards <= 4u);
    __CPROVER_assume(s1 < n_shards && s2 < n_shards && s1 < s2);

    uint32_t lo1 = shard_lo(rows, n_shards, s1);
    uint32_t hi1 = shard_hi(rows, n_shards, s1);
    uint32_t lo2 = shard_lo(rows, n_shards, s2);
    uint32_t hi2 = shard_hi(rows, n_shards, s2);
    assert(lo1 <= hi1);
    assert(lo2 <= hi2);
    assert(hi1 <= lo2);
    assert((lo1 % 16u) == 0u || lo1 == rows);
    assert((lo2 % 16u) == 0u || lo2 == rows);
    assert(shard_lo(rows, n_shards, 0u) == 0u);
    assert(shard_hi(rows, n_shards, n_shards - 1u) == rows);

    /* 4. Concrete Q2_0_EMMU + EoRA row-shard 0-ULP equivalence check. */
    int32_t q2_row[32];
    int32_t u_row[32];
    int32_t vx = 7;
    int32_t full_out[32];
    int32_t shard_out[32];
    for (uint32_t r = 0u; r < 32u; r++) {
        q2_row[r] = (int32_t)(r * 3u + 5u);
        u_row[r]  = (int32_t)(r + 1u);
        full_out[r] = q2_row[r] + u_row[r] * vx;
        shard_out[r] = 0;
    }
    for (uint32_t s = 0u; s < 2u; s++) {
        uint32_t lo = shard_lo(32u, 2u, s);
        uint32_t hi = shard_hi(32u, 2u, s);
        for (uint32_t r = lo; r < hi; r++) {
#ifdef MUTANT_Q2_EORA_MISSING_EPILOGUE
            shard_out[r] = q2_row[r];
#else
            shard_out[r] = q2_row[r] + u_row[r] * vx;
#endif
        }
    }
    for (uint32_t r = 0u; r < 32u; r++) {
        assert(shard_out[r] == full_out[r]);
    }
    return 0;
}
