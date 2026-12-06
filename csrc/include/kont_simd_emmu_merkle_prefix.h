/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for ADR-0105:
 *   EMMU Super32 Merkle-Sealed Prefix Block Deduplication & Unified 40-Layer
 *   Hybrid (`30L` 5-Tier GDN + `10L` `1,024x` Mixed-KV GQA) Ping-Pong Graph.
 *
 * Strictly Stateless C Mechanism (`policy_bits == 0`):
 *   - Chained 64-bit FNV-1a Merkle fingerprint per 32-token Super32 block binds
 *     `(parent_hash, weaver_domain, layer_kind, token_ids[0..31])` into a non-zero
 *     u64 seal, making cross-tenant deduplication impossible by construction.
 *   - Prefix-chain monotonicity: longest common prefix `lcp` stops at the FIRST
 *     mismatching block across any pair of branches (zero suffix corruption).
 *   - Disjoint suffix slot validation: for `blk >= lcp`, every branch MUST hold
 *     a strictly private physical slot (zero cross-branch write races).
 *   - Hybrid layer schedule guard: validates Qwen4-35B-A3B 3:1 schedule
 *     (`30` GDN + `10` GQA = `40` layers) and Gemma-4 (`30` GQA) fail-closed.
 */

#ifndef KONT_SIMD_EMMU_MERKLE_PREFIX_H
#define KONT_SIMD_EMMU_MERKLE_PREFIX_H

#include "kont_simd_emmu_tier_migrate.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Pure-C11 Single-Source Contract Predicates (Verified by CBMC & Runtime)
 * ========================================================================= */

#define KONT_EMMU_LAYER_KIND_GDN_5TIER     0u
#define KONT_EMMU_LAYER_KIND_GQA_MIX1024X  1u
#define KONT_EMMU_MERKLE_MAX_LAYERS        128u
#define KONT_EMMU_FNV64_OFFSET             14695981039346656037ULL
#define KONT_EMMU_FNV64_PRIME              1099511628211ULL

static inline uint64_t kont_emmu_merkle_mix_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)(v & 0xFFu);         h *= KONT_EMMU_FNV64_PRIME;
    h ^= (uint64_t)((v >> 8u)  & 0xFFu);h *= KONT_EMMU_FNV64_PRIME;
    h ^= (uint64_t)((v >> 16u) & 0xFFu);h *= KONT_EMMU_FNV64_PRIME;
    h ^= (uint64_t)((v >> 24u) & 0xFFu);h *= KONT_EMMU_FNV64_PRIME;
    return h;
}

static inline uint64_t kont_emmu_merkle_mix_u64(uint64_t h, uint64_t v) {
    h = kont_emmu_merkle_mix_u32(h, (uint32_t)(v & 0xFFFFFFFFULL));
    h = kont_emmu_merkle_mix_u32(h, (uint32_t)(v >> 32u));
    return h;
}

/* Chained non-zero Merkle block seal binding `parent_hash`, `weaver_domain`, `layer_kind`,
 * and all `blk_tokens` token IDs. Returns 0 (fail-closed) if `weaver_domain == 0`. */
static inline uint64_t kont_emmu_merkle_block_hash(uint64_t parent_hash,
                                                   uint32_t weaver_domain,
                                                   uint32_t layer_kind,
                                                   const uint32_t *tok_ids,
                                                   uint32_t blk_tokens) {
#ifndef MUTANT_MERKLE_ALLOW_ZERO_DOMAIN
    if (weaver_domain == 0u) return 0ULL;
#endif
    if (!tok_ids || blk_tokens == 0u) return 0ULL;
    uint64_t h = KONT_EMMU_FNV64_OFFSET;
#ifndef MUTANT_MERKLE_DROP_PARENT_CHAIN
    h = kont_emmu_merkle_mix_u64(h, parent_hash);
#else
    (void)parent_hash;
#endif
#ifndef MUTANT_MERKLE_DROP_TENANT_BINDING
    h = kont_emmu_merkle_mix_u32(h, weaver_domain);
#else
    (void)weaver_domain;
#endif
    h = kont_emmu_merkle_mix_u32(h, layer_kind);
    for (uint32_t t = 0u; t < blk_tokens; ++t) {
        h = kont_emmu_merkle_mix_u32(h, tok_ids[t]);
    }
    return (h == 0ULL) ? 1ULL : h;
}

/* Fail-closed prefix-block dedup admissibility between two branches `a` and `b`:
 *   - BOTH branches MUST share identical non-zero `weaver_domain`
 *   - BOTH blocks MUST have clean Seqlock `(seq & 3) == 0`
 *   - Merkle seals MUST be non-zero and bit-identical! */
static inline int kont_emmu_merkle_prefix_dedup_admissible(uint32_t dom_a,
                                                           uint32_t dom_b,
                                                           uint32_t seq_a,
                                                           uint32_t seq_b,
                                                           uint64_t hash_a,
                                                           uint64_t hash_b) {
#ifndef MUTANT_MERKLE_CROSS_TENANT_DEDUP
    if (dom_a == 0u || dom_a != dom_b) return 0;
#else
    (void)dom_a; (void)dom_b;
#endif
#ifndef MUTANT_MERKLE_DEDUP_DIRTY_SEQ
    if ((seq_a & 3u) != 0u || (seq_b & 3u) != 0u) return 0;
#else
    (void)seq_a; (void)seq_b;
#endif
#ifdef MUTANT_MERKLE_ALLOW_ZERO_HASH
    return (hash_a == hash_b) ? 1 : 0;
#else
    return (hash_a != 0ULL && hash_a == hash_b) ? 1 : 0;
#endif
}

/* Computes the exact Longest Common Prefix (LCP) block count across `B` branches.
 * Stops strictly at the FIRST mismatching block (prefix-chain monotonicity!). */
static inline uint32_t kont_emmu_merkle_lcp_blocks(const uint64_t *branch_hashes,
                                                   const uint32_t *branch_domains,
                                                   uint32_t B,
                                                   uint32_t n_blocks) {
    if (!branch_hashes || !branch_domains || B == 0u || n_blocks == 0u) return 0u;
    const uint32_t dom0 = branch_domains[0];
    if (dom0 == 0u) return 0u;
    for (uint32_t b = 1u; b < B; ++b) {
        if (branch_domains[b] != dom0) return 0u;
    }
    uint32_t lcp = 0u;
    for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
        const uint64_t h0 = branch_hashes[blk];
        if (h0 == 0ULL) break;
        int all_eq = 1;
        for (uint32_t b = 1u; b < B; ++b) {
            if (branch_hashes[(size_t)b * (size_t)n_blocks + (size_t)blk] != h0) {
                all_eq = 0;
                break;
            }
        }
        if (!all_eq) {
#ifdef MUTANT_MERKLE_SKIP_MISMATCH_GAP
            continue; /* BUG: skips gap and falsely merges post-divergence suffix! */
#else
            break;
#endif
        }
        lcp++;
    }
    return lcp;
}

/* Suffix disjointness guard: verifies two distinct branches (`b0 != b1`) do NOT
 * share a physical mutable suffix slot for `blk >= lcp`. */
static inline int kont_emmu_merkle_suffix_slot_disjoint(uint32_t blk,
                                                        uint32_t lcp,
                                                        uint32_t phys_a,
                                                        uint32_t phys_b) {
    if (blk < lcp) {
        return (phys_a == phys_b) ? 1 : 0; /* shared read-only prefix */
    }
#ifdef MUTANT_MERKLE_ALLOW_SUFFIX_ALIAS
    (void)phys_a; (void)phys_b;
    return 1;
#else
    return (phys_a != phys_b) ? 1 : 0;     /* strictly private mutable suffix */
#endif
}

/* Hybrid Layer-Schedule Validator (covers Qwen4-35B-A3B 30L GDN + 10L GQA = 40L
 * and Gemma-4 30L GQA): rejects unknown layer kinds or zero layers. */
static inline int kont_emmu_hybrid_schedule_valid(const uint8_t *layer_kinds,
                                                  uint32_t n_layers,
                                                  uint32_t *out_gdn_cnt,
                                                  uint32_t *out_gqa_cnt) {
    if (!layer_kinds || n_layers == 0u || n_layers > KONT_EMMU_MERKLE_MAX_LAYERS) return 0;
    uint32_t gdn = 0u, gqa = 0u;
    for (uint32_t l = 0u; l < n_layers; ++l) {
        if (layer_kinds[l] == KONT_EMMU_LAYER_KIND_GDN_5TIER) gdn++;
        else if (layer_kinds[l] == KONT_EMMU_LAYER_KIND_GQA_MIX1024X) gqa++;
        else {
#ifdef MUTANT_MERKLE_ALLOW_UNKNOWN_LAYER
            continue;
#else
            return 0;
#endif
        }
    }
    if (out_gdn_cnt) *out_gdn_cnt = gdn;
    if (out_gqa_cnt) *out_gqa_cnt = gqa;
    return 1;
}

/* Exact physical KV block count with Merkle prefix dedup vs naive unshared storage:
 *   - Naive:  `B * n_blocks`
 *   - Dedup:  `lcp + B * (n_blocks - lcp)`
 *   - Saved:  `(B - 1) * lcp` physical blocks! */
static inline uint64_t kont_emmu_merkle_dedup_physical_blocks(uint32_t B,
                                                              uint32_t n_blocks,
                                                              uint32_t lcp) {
    if (lcp > n_blocks) lcp = n_blocks;
    return (uint64_t)lcp + (uint64_t)B * (uint64_t)(n_blocks - lcp);
}

/* =========================================================================
 * 2. Stateless Multi-Branch Chained Merkle Seal Generator
 * ========================================================================= */

static inline int32_t kont_emmu_merkle_seal_wave_blocks(const uint32_t *tok_ids,
                                                        const uint32_t *branch_domains,
                                                        uint32_t B,
                                                        uint32_t n_blocks,
                                                        uint32_t blk_tokens,
                                                        uint32_t layer_kind,
                                                        uint64_t *out_hashes,
                                                        uint32_t *out_lcp) {
    if (!tok_ids || !branch_domains || !out_hashes ||
        B == 0u || B > KONT_EMMU_PIPE_MAX_BATCH ||
        n_blocks == 0u || n_blocks > KONT_EMMU_PIPE_MAX_BLOCKS ||
        blk_tokens == 0u) {
        return 0;
    }
    for (uint32_t b = 0u; b < B; ++b) {
        const uint32_t dom = branch_domains[b];
        if (dom == 0u) return 0;
        uint64_t parent = KONT_EMMU_FNV64_OFFSET;
        for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
            const size_t toff = ((size_t)b * (size_t)n_blocks + (size_t)blk) * (size_t)blk_tokens;
            const uint64_t h = kont_emmu_merkle_block_hash(parent, dom, layer_kind,
                                                           tok_ids + toff, blk_tokens);
            if (h == 0ULL) return 0;
            out_hashes[(size_t)b * (size_t)n_blocks + (size_t)blk] = h;
            parent = h;
        }
    }
    if (out_lcp) {
        *out_lcp = kont_emmu_merkle_lcp_blocks(out_hashes, branch_domains, B, n_blocks);
    }
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_EMMU_MERKLE_PREFIX_H */
