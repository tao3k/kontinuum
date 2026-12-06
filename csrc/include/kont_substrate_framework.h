/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * C Substrate Mechanism Framework Contract (`ADR-0089`):
 *   Seals the strict architectural wall between:
 *     - Framework 1 (C Substrate Mechanism Framework): stateless, bounded,
 *       zero-policy hardware microkernels, off-heap physical slabs, immutable
 *       Scheme-compiled Plan Bytecode execution, and read-only probes.
 *     - Framework 2 (Gerbil-SMP Scheme Dynamic Framework): composable POO/MOP
 *       strategies, adaptive wave budgeting, per-worker zero-alloc concurrency
 *       slabs, Chase-Lev work-stealing waves, and algebraic continuations.
 *
 * Formal Guarantees (Lean 4 + CBMC 6.11.0 + Strict Executable SysML v2):
 *   1. Closed 4-role mask (`MICROKERNEL | SLAB_ARENA | PLAN_VM | PROBE`) and
 *      strict zero-policy law (`policy_bits == 0`).
 *   2. Fixed 48-byte FNV-64-signed capability manifest for Scheme runtime
 *      introspection (`kont_substrate_framework_query_caps`).
 *   3. Disjoint per-worker slab and per-request wave slice indexing contracts.
 */

#ifndef KONT_SUBSTRATE_FRAMEWORK_H
#define KONT_SUBSTRATE_FRAMEWORK_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SUBSTRATE_FW_MAGIC             0x4B534657u /* "KSFW" */
#define KONT_SUBSTRATE_FW_ABI_VERSION       1u
#define KONT_SUBSTRATE_FW_WIRE_U64_WORDS    6u

/* Strict 4-Role Ceiling for Native C Substrate Mechanism Framework */
#define KONT_SUBSTRATE_ROLE_MICROKERNEL     (1u << 0)
#define KONT_SUBSTRATE_ROLE_SLAB_ARENA      (1u << 1)
#define KONT_SUBSTRATE_ROLE_PLAN_VM         (1u << 2)
#define KONT_SUBSTRATE_ROLE_PROBE           (1u << 3)
#define KONT_SUBSTRATE_ROLE_ALLOWED_MASK    0x0Fu
#define KONT_SUBSTRATE_POLICY_NONE          0u

/* Hardware ISA & Microkernel Capability Bits Advertised to Scheme Framework */
#define KONT_SUBSTRATE_CAP_ARM64_NEON       (1u << 0)
#define KONT_SUBSTRATE_CAP_HW_FP16          (1u << 1)
#define KONT_SUBSTRATE_CAP_Q4_4B32R         (1u << 2)
#define KONT_SUBSTRATE_CAP_Q8_4B4R          (1u << 3)
#define KONT_SUBSTRATE_CAP_GDN_COL16        (1u << 4)
#define KONT_SUBSTRATE_CAP_GQA_GROUP4       (1u << 5)
#define KONT_SUBSTRATE_CAP_NGRAM_NEON       (1u << 6)
#define KONT_SUBSTRATE_CAP_BITSET_NEON      (1u << 7)
#define KONT_SUBSTRATE_CAP_PLAN_BYTECODE    (1u << 8)
#define KONT_SUBSTRATE_CAP_LOCKFREE_POOL    (1u << 9)
#define KONT_SUBSTRATE_CAP_ARM_SDOT         (1u << 10)
#define KONT_SUBSTRATE_CAP_ARM_I8MM         (1u << 11)
#define KONT_SUBSTRATE_CAP_Q4K_I8MM         (1u << 12)
#define KONT_SUBSTRATE_CAP_FUSED_GLU_I8MM   (1u << 13)
#define KONT_SUBSTRATE_CAP_Q6K_I8MM         (1u << 14)
#define KONT_SUBSTRATE_CAP_MIXED_LAYER_GRAPH (1u << 15)
#define KONT_SUBSTRATE_CAP_RMSNORM_Q8_FUSED (1u << 16)
#define KONT_SUBSTRATE_CAP_STREAM_SPARSE_LMHEAD (1u << 17)
#define KONT_SUBSTRATE_CAP_GDN_CHUNKED_WY   (1u << 18)
#define KONT_SUBSTRATE_CAP_GDN_PREFIX_COMMIT (1u << 19)
#define KONT_SUBSTRATE_CAP_EMMU_SUPER32_ATTN (1u << 20)
#define KONT_SUBSTRATE_CAP_EMMU_STRAT_GDN_WY (1u << 21)
#define KONT_SUBSTRATE_CAP_EMMU_BATCHED_SUPER32 (1u << 22)
#define KONT_SUBSTRATE_CAP_EMMU_NEON_STRAT_CODEC (1u << 23)
#define KONT_SUBSTRATE_CAP_EMMU_FUSED_PIPELINE  (1u << 24)
#define KONT_SUBSTRATE_CAP_EMMU_FP16_KV_2D      (1u << 25)
#define KONT_SUBSTRATE_CAP_EMMU_INT8_I8MM_KV    (1u << 26)
#define KONT_SUBSTRATE_CAP_EMMU_MIXED_KV_1024X  (1u << 27)
#define KONT_SUBSTRATE_CAP_EMMU_TIER_MIGRATE_OVERLAP (1u << 28)
#define KONT_SUBSTRATE_CAP_EMMU_MERKLE_HYBRID        (1u << 29)
#define KONT_SUBSTRATE_CAP_EMMU_SPEC_TREE_I8MM_GDN   (1u << 30)
#define KONT_SUBSTRATE_CAP_EMMU_METAL_ASYNC_FFN      (1u << 31)

/* Fixed 48-byte (6 x uint64_t) Capability Manifest for Zero-Copy Scheme FFI. */
typedef struct {
    uint32_t magic;
    uint32_t abi_version;
    uint32_t role_mask;
    uint32_t policy_bits;        /* MUST be 0: zero C-side policy/heuristics */
    uint32_t isa_caps_mask;
    uint32_t pool_threads;
    uint32_t k_tile_blks;
    uint32_t r_panel_rows;
    uint32_t deltanet_col_tile;
    uint32_t reserved;
    uint64_t digest_fnv64;
} kont_substrate_framework_caps_t;

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(kont_substrate_framework_caps_t) == 48u,
               "kont_substrate_framework_caps_t must remain a fixed 48-byte ABI struct");
#endif

/* =========================================================================
 * 1. Pure-C11 Formal Contract Guards (Verified Directly by CBMC 6.11.0)
 * ========================================================================= */

static inline uint64_t kont_substrate_fw_fnv64_u32(uint64_t h, uint32_t v) {
    h ^= (uint64_t)(v & 0xFFu);        h *= 1099511628211ULL;
    h ^= (uint64_t)((v >> 8) & 0xFFu); h *= 1099511628211ULL;
    h ^= (uint64_t)((v >> 16) & 0xFFu);h *= 1099511628211ULL;
    h ^= (uint64_t)((v >> 24) & 0xFFu);h *= 1099511628211ULL;
    return h;
}

static inline uint64_t kont_substrate_fw_caps_digest(const kont_substrate_framework_caps_t *c) {
    uint64_t h = 14695981039346656037ULL;
    h = kont_substrate_fw_fnv64_u32(h, c->magic);
    h = kont_substrate_fw_fnv64_u32(h, c->abi_version);
    h = kont_substrate_fw_fnv64_u32(h, c->role_mask);
    h = kont_substrate_fw_fnv64_u32(h, c->policy_bits);
    h = kont_substrate_fw_fnv64_u32(h, c->isa_caps_mask);
    h = kont_substrate_fw_fnv64_u32(h, c->pool_threads);
    h = kont_substrate_fw_fnv64_u32(h, c->k_tile_blks);
    h = kont_substrate_fw_fnv64_u32(h, c->r_panel_rows);
    h = kont_substrate_fw_fnv64_u32(h, c->deltanet_col_tile);
    h = kont_substrate_fw_fnv64_u32(h, c->reserved);
    return (h == 0ULL) ? 1ULL : h;
}

static inline int32_t kont_substrate_fw_role_admissible(uint32_t role_mask, uint32_t policy_bits) {
    if (role_mask == 0u) return 0;
    if ((role_mask & ~KONT_SUBSTRATE_ROLE_ALLOWED_MASK) != 0u) return 0;
    if (policy_bits != KONT_SUBSTRATE_POLICY_NONE) return 0;
    return 1;
}

static inline int32_t kont_substrate_fw_caps_valid(const kont_substrate_framework_caps_t *c) {
    if (!c) return 0;
    if (c->magic != KONT_SUBSTRATE_FW_MAGIC) return 0;
    if (c->abi_version != KONT_SUBSTRATE_FW_ABI_VERSION) return 0;
    if (!kont_substrate_fw_role_admissible(c->role_mask, c->policy_bits)) return 0;
    if (c->pool_threads == 0u) return 0;
    if (c->k_tile_blks == 0u || c->r_panel_rows == 0u || c->deltanet_col_tile == 0u) return 0;
    if (c->reserved != 0u) return 0;
    if (c->digest_fnv64 != kont_substrate_fw_caps_digest(c)) return 0;
    return 1;
}

static inline size_t kont_substrate_fw_worker_slab_offset(uint32_t worker_id, uint32_t slab_stride) {
    return (size_t)worker_id * (size_t)slab_stride;
}

static inline size_t kont_substrate_fw_wave_slice_offset(uint32_t req_idx, uint32_t stride, uint32_t elem) {
    return (size_t)req_idx * (size_t)stride + (size_t)elem;
}

static inline uint32_t kont_substrate_fw_clamp_workers(uint32_t n_reqs, uint32_t desired, uint32_t max_workers) {
    if (n_reqs == 0u || max_workers == 0u) return 0u;
    uint32_t w = (desired < 1u) ? 1u : desired;
    if (w > n_reqs) w = n_reqs;
    if (w > max_workers) w = max_workers;
    return w;
}

/* =========================================================================
 * 2. Read-Only Runtime Capability Probe (Stateless Mechanism Entry Point)
 * ========================================================================= */

void kont_substrate_framework_query_caps(kont_substrate_framework_caps_t *out);
int32_t kont_substrate_framework_pack_caps_u64(uint64_t *out6);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SUBSTRATE_FRAMEWORK_H */
