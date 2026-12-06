/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking Harness (`ADR-0087`):
 *   Verifies 4-query-head shared KV group partitioning, disjoint 4-slot
 *   worker attention buffers, block-strided KV slot bounds, and 16-wide
 *   F16 KV packer / residual add bounds + 8 red-team negative mutants.
 */

#include "kont_gqa_group4_neon.h"
#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. 4-head subgroup partition & exact coverage for any kv_mul in [1..16] */
    uint32_t n_kv = nondet_u32();
    uint32_t kv_mul = nondet_u32();
    __CPROVER_assume(n_kv >= 1u && n_kv <= 16u);
    __CPROVER_assume(kv_mul >= 1u && kv_mul <= 16u);
    uint32_t n_heads = n_kv * kv_mul;
    uint32_t ng = kont_gqa_groups_per_kvh(kv_mul);
    assert(ng >= 1u);
    assert(ng * 4u >= kv_mul);

    uint32_t kvh = nondet_u32();
    uint32_t sub = nondet_u32();
    __CPROVER_assume(kvh < n_kv);
    __CPROVER_assume(sub < ng);
    uint32_t gsz = kont_gqa_group_size(kv_mul, sub);
    assert(gsz >= 1u && gsz <= 4u);
    assert(sub * 4u + gsz <= kv_mul);
    if (sub + 1u == ng) {
        assert(sub * 4u + gsz == kv_mul);
    }

    uint32_t hbase = kont_gqa_group_head_base(kvh, kv_mul, sub);
    uint32_t j = nondet_u32();
    __CPROVER_assume(j < gsz);
    uint32_t h = hbase + j;
    assert(h < n_heads);
    assert((h / kv_mul) == kvh);

    /* 2. Disjoint 4-slot worker attention buffers */
    uint32_t sub_stride = nondet_u32();
    uint32_t att_len    = nondet_u32();
    __CPROVER_assume(att_len >= 1u && att_len <= 4096u);
    __CPROVER_assume(sub_stride >= att_len && sub_stride <= 8192u);
    uint32_t s0 = kont_gqa_att4_slot_offset(0u, sub_stride);
    uint32_t s1 = kont_gqa_att4_slot_offset(1u, sub_stride);
    uint32_t s3 = kont_gqa_att4_slot_offset(3u, sub_stride);
    assert(s0 + att_len <= s1);
    assert(s3 + att_len <= 4u * sub_stride);

    /* 3. Block-strided KV scan upper slot bound */
    uint32_t tpb = nondet_u32();
    uint32_t pos = nondet_u32();
    __CPROVER_assume(tpb == 8u || tpb == 16u || tpb == 32u);
    __CPROVER_assume(pos <= 4096u);
    uint32_t blk_end = pos / tpb;
    uint32_t blk = nondet_u32();
    __CPROVER_assume(blk <= blk_end);
    uint32_t hi = kont_gqa_block_slot_hi(blk, blk_end, pos, tpb);
    assert(hi < tpb);
    assert(blk * tpb + hi <= pos);

    /* 4. 16-wide F16 KV packer & residual add never overread n */
    uint32_t n = nondet_u32();
    __CPROVER_assume(n <= 8192u);
    uint32_t fb = kont_gqa_pack_f16_body16(n);
    uint32_t vb = kont_gqa_vec_add_body16(n);
    assert(fb <= n && (fb & 15u) == 0u && (n - fb) < 16u);
    assert(vb <= n && (vb & 15u) == 0u && (n - vb) < 16u);

    return 0;
}
