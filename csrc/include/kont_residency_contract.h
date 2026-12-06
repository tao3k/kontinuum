/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Plane-2 <-> Plane-3 Boundary Contract
 * (`REQ-EMMU-25`) & Multi-Shard Open-Strata Validation Guards (`REQ-EMMU-24`).
 *
 * Architectural Separation Law:
 *   - Plane 2 (Gerbil-POO Scheme in `runtime/residency/`): owns open `N >= 1`
 *     composable residency strata graphs, C4 precedence plans, hot/cold policy,
 *     and adaptive orchestration stages.
 *   - Plane 3 (C11 / ARM64 NEON / Metal in `csrc/`): owns lock-free zero-copy
 *     execution (`mmap`, Metal windows, SPSC E-Core prefetch, NEON codecs,
 *     QSBR reclaim) with ZERO Scheme callbacks on the hot path, ZERO hardcoded
 *     model names, and ZERO closed 2-tier/3-tier cardinality locks.
 *
 * Directly `#include`d by CBMC (`dev/proofs/cbmc/epistemic-mmu-gguf-kexb-pipeline-c11`).
 */

#ifndef KONTINUUM_RESIDENCY_CONTRACT_H
#define KONTINUUM_RESIDENCY_CONTRACT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_PLANE_2_SCHEME_POLICY     = 2u,
    KONT_PLANE_3_NATIVE_ACTUATOR   = 3u,
    KONT_RESIDENCY_CONTRACT_VER    = 1u,
    KONT_RESIDENCY_MAX_OPEN_STRATA = 16u, /* open composable table, never closed 2/3-tier! */
    KONT_RESIDENCY_STRATUM_NATIVE  = 0u,
    KONT_RESIDENCY_STRATUM_Q2_EMMU = 1u
};

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L && !defined(__cplusplus)
_Static_assert(KONT_RESIDENCY_MAX_OPEN_STRATA >= 8u,
               "Residency strata mesh must remain open-world (>= 8 composable strata)");
#endif

/* Plane-2 -> Plane-3 Lowered Command Envelope (validated fail-closed at entry). */
typedef struct {
    uint32_t contract_version;
    uint32_t plane_origin;          /* MUST be KONT_PLANE_2_SCHEME_POLICY (2) */
    uint32_t open_strata_count;     /* MUST be in [1..KONT_RESIDENCY_MAX_OPEN_STRATA] */
    uint32_t target_stratum_id;     /* MUST be < open_strata_count */
    uint32_t zero_hotpath_callback; /* MUST be 1 (no Plane-3 -> Scheme callback) */
    uint32_t lookahead_depth;
    uint32_t cooldown_epochs;
} kont_residency_cmd_t;

/* Single-source Plane-2 -> Plane-3 boundary admission guard (CBMC-verified). */
static inline int kont_residency_cmd_admitted(const kont_residency_cmd_t *cmd) {
    if (!cmd) return 0;
#ifdef MUTANT_CONTRACT_SKIP_VERSION
    (void)cmd->contract_version;
#else
    if (cmd->contract_version != KONT_RESIDENCY_CONTRACT_VER) return 0;
#endif
#ifdef MUTANT_CONTRACT_ALLOW_NON_PLANE2
    (void)cmd->plane_origin;
#else
    if (cmd->plane_origin != KONT_PLANE_2_SCHEME_POLICY) return 0;
#endif
#ifdef MUTANT_CONTRACT_ALLOW_ZERO_STRATA
    (void)cmd->open_strata_count;
#else
    if (cmd->open_strata_count == 0u ||
        cmd->open_strata_count > KONT_RESIDENCY_MAX_OPEN_STRATA) return 0;
#endif
#ifdef MUTANT_CONTRACT_ALLOW_STRATUM_OOB
    (void)cmd->target_stratum_id;
#else
    if (cmd->target_stratum_id >= cmd->open_strata_count) return 0;
#endif
#ifdef MUTANT_CONTRACT_ALLOW_HOTPATH_CALLBACK
    (void)cmd->zero_hotpath_callback;
#else
    if (cmd->zero_hotpath_callback != 1u) return 0;
#endif
    return 1;
}

/* Overflow-checked multi-shard GGUF tensor span validator (CBMC-verified). */
static inline int kont_gguf_kexb_span_ok(uint32_t shard_idx,
                                         uint32_t n_shards,
                                         uint64_t file_off,
                                         uint64_t byte_len,
                                         uint64_t shard_size) {
#ifdef MUTANT_GGUF_ALLOW_SHARD_OOB
    (void)shard_idx; (void)n_shards;
#else
    if (shard_idx >= n_shards) return 0;
#endif
    if (byte_len == 0u || file_off > shard_size) return 0;
#ifdef MUTANT_GGUF_ALLOW_SPAN_OVERFLOW
    return 1;
#else
    return (byte_len <= shard_size - file_off) ? 1 : 0;
#endif
}

/* Open-strata compact Q2_0_EMMU admission guard: pinned hot slots stay 0-ULP native. */
static inline int kont_residency_compact_stratum_admitted(uint32_t is_pinned_hot,
                                                          uint32_t stratum_id,
                                                          uint32_t open_strata_count,
                                                          uint32_t ggml_dtype,
                                                          uint64_t byte_len) {
#ifdef MUTANT_COMPACT_DOWNGRADE_PINNED_HOT
    (void)is_pinned_hot;
    is_pinned_hot = 0u;
#endif
    if (is_pinned_hot != 0u) return 0;
    if (open_strata_count == 0u || stratum_id >= open_strata_count) return 0;
    if (ggml_dtype != 2u) return 0; /* GGML Q4_0 == 2 */
    if (byte_len == 0u || (byte_len % 18u) != 0u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_RESIDENCY_CONTRACT_H */
