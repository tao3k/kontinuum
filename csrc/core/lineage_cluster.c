/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Canonical Cross-Backend COW Prefix-Lineage Cluster Planner
 * (`csrc/core/lineage_cluster.c`):
 *   Single source of truth for grouping arbitrary scrambled multi-repo batches
 *   by physical COW prefix block identity (`page_table[b * max_blks + k]`) into
 *   pure-lineage 4-row (`cow4`) or 8-row (`cow8`) threadgroups with exact
 *   all-pairs minimum shared-prefix block count `tg_shared_blks[g]` (zero
 *   sandwiched >4K private-suffix aliasing) and exact avoided KV-slab reads.
 *   Shared across NVIDIA CUDA (`cuda_lineage_gqa.cuh`), Apple Metal, and
 *   Gerbil Scheme FFI (`c-kont-lineage-build-plan-flat`).
 */

#include "kont_abi.h"

#include <stdint.h>
#include <stddef.h>

#ifndef KONT_LINEAGE_CLUSTER_MAX_B
#define KONT_LINEAGE_CLUSTER_MAX_B      256u
#endif
#ifndef KONT_LINEAGE_CLUSTER_MAX_GROUPS
#define KONT_LINEAGE_CLUSTER_MAX_GROUPS 64u
#endif
#define KONT_LINEAGE_MIN_SHARED_BLKS    4u

static uint32_t lc_row_full_blocks(const uint32_t *positions, uint32_t b,
                                   uint32_t max_blks, uint32_t tpb) {
    if (!positions || tpb == 0u) return 0u;
    uint32_t pos = positions[b];
    if (pos == UINT32_MAX) return max_blks;
    uint32_t full = (pos + 1u) / tpb;
    if (full > max_blks) full = max_blks;
    return full;
}

static uint32_t lc_lcp_phys_blocks(const int32_t *page_table,
                                   const uint32_t *positions,
                                   uint32_t a, uint32_t b,
                                   uint32_t max_blks, uint32_t tpb) {
    uint32_t fa = lc_row_full_blocks(positions, a, max_blks, tpb);
    uint32_t fb = lc_row_full_blocks(positions, b, max_blks, tpb);
    uint32_t lim = (fa < fb) ? fa : fb;
    const int32_t *ba = page_table + (size_t)a * max_blks;
    const int32_t *bb = page_table + (size_t)b * max_blks;
    uint32_t k = 0u;
    while (k < lim && ba[k] >= 0 && ba[k] == bb[k]) ++k;
    return k;
}

static int lc_cmp_rows(const int32_t *page_table, const uint32_t *positions,
                       uint32_t a, uint32_t b, uint32_t max_blks, uint32_t tpb) {
    uint32_t fa = lc_row_full_blocks(positions, a, max_blks, tpb);
    uint32_t fb = lc_row_full_blocks(positions, b, max_blks, tpb);
    uint32_t lim = (fa < fb) ? fa : fb;
    const int32_t *ba = page_table + (size_t)a * max_blks;
    const int32_t *bb = page_table + (size_t)b * max_blks;
    for (uint32_t k = 0u; k < lim; ++k) {
        if (ba[k] != bb[k]) return (ba[k] < bb[k]) ? -1 : 1;
    }
    if (fa != fb) return (fa > fb) ? -1 : 1;
    return (a < b) ? -1 : (a > b ? 1 : 0);
}

int32_t kont_lineage_build_plan_flat(const int32_t *page_table,
                                     const uint32_t *positions,
                                     uint32_t B,
                                     uint32_t max_blks,
                                     uint32_t tpb,
                                     uint32_t *out_lineage_rows,
                                     uint32_t *out_tg_shared_blks,
                                     uint32_t *out_tg_rows,
                                     uint32_t *out_n_groups,
                                     uint64_t *out_slabs_saved) {
    if (out_tg_rows)    *out_tg_rows    = 0u;
    if (out_n_groups)   *out_n_groups   = 0u;
    if (out_slabs_saved) *out_slabs_saved = 0ULL;
    if (!page_table || !positions || !out_lineage_rows || !out_tg_shared_blks) return 0;
    if (B < 2u || B > KONT_LINEAGE_CLUSTER_MAX_B || max_blks == 0u || tpb != 16u) return 0;

    uint32_t sorted[KONT_LINEAGE_CLUSTER_MAX_B];
    for (uint32_t i = 0u; i < B; ++i) sorted[i] = i;

    /* Canonical deterministic insertion sort placing same-lineage rows contiguously. */
    for (uint32_t i = 1u; i < B; ++i) {
        uint32_t key = sorted[i];
        uint32_t j = i;
        while (j > 0u && lc_cmp_rows(page_table, positions, key, sorted[j - 1u], max_blks, tpb) < 0) {
            sorted[j] = sorted[j - 1u];
            --j;
        }
        sorted[j] = key;
    }

    /* Partition into maximal pure-lineage clusters (LCP >= KONT_LINEAGE_MIN_SHARED_BLKS). */
    uint32_t cl_start[KONT_LINEAGE_CLUSTER_MAX_B];
    uint32_t cl_len[KONT_LINEAGE_CLUSTER_MAX_B];
    uint32_t n_cl = 0u;
    uint32_t max_cl = 0u;
    uint32_t i = 0u;
    while (i < B) {
        uint32_t j = i + 1u;
        while (j < B &&
               lc_lcp_phys_blocks(page_table, positions, sorted[i], sorted[j], max_blks, tpb) >= KONT_LINEAGE_MIN_SHARED_BLKS) {
            ++j;
        }
        uint32_t len = j - i;
        cl_start[n_cl] = i;
        cl_len[n_cl] = len;
        if (len > max_cl) max_cl = len;
        n_cl++;
        i = j;
    }

    const uint32_t tg_rows = (max_cl <= 4u) ? 4u : 8u;
    uint32_t n_groups = 0u;
    uint64_t saved = 0ULL;
    int32_t active = 0;

    for (uint32_t c = 0u; c < n_cl; ++c) {
        uint32_t pos = cl_start[c];
        uint32_t rem = cl_len[c];
        while (rem > 0u) {
            if (n_groups >= KONT_LINEAGE_CLUSTER_MAX_GROUPS) return 0;
            uint32_t cnt = (rem < tg_rows) ? rem : tg_rows;
            uint32_t base = n_groups * tg_rows;
            for (uint32_t k = 0u; k < tg_rows; ++k) {
                out_lineage_rows[base + k] = (k < cnt) ? sorted[pos + k] : 0xFFFFFFFFu;
            }
            uint32_t sh = 0u;
            if (cnt >= 2u) {
                /* Exact all-pairs minimum LCP across all rows in this CTA (unbounded >4K safe). */
                sh = lc_lcp_phys_blocks(page_table, positions, sorted[pos], sorted[pos + 1u], max_blks, tpb);
                for (uint32_t k = 2u; k < cnt && sh > 0u; ++k) {
                    uint32_t lcp = lc_lcp_phys_blocks(page_table, positions, sorted[pos], sorted[pos + k], max_blks, tpb);
                    if (lcp < sh) sh = lcp;
                }
            }
            out_tg_shared_blks[n_groups] = sh;
            if (cnt >= 2u && sh >= KONT_LINEAGE_MIN_SHARED_BLKS) {
                saved += (uint64_t)(cnt - 1u) * (uint64_t)sh;
                active = 1;
            }
            n_groups++;
            pos += cnt;
            rem -= cnt;
        }
    }

    if (out_tg_rows)     *out_tg_rows     = tg_rows;
    if (out_n_groups)    *out_n_groups    = n_groups;
    if (out_slabs_saved) *out_slabs_saved = saved;
    return active;
}
