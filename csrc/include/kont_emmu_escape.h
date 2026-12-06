/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for EMMU Closed-Loop
 * Escape-Velocity Engine (`REQ-EMMU-15`, >= 1,200 effective task-tok/s on
 * Qwen4-35B-A3B & Gemma-4-26B-A4B) and Agent Protocol Guard (`REQ-EMMU-16`):
 *   - Composes EMMU Plane-A/NEON Ghost verification, Tier-3 Pack-Store zero-syscall
 *     restore, Plane B verified symbolic `<think>` escape, Plane A Byte-DFA /
 *     CopySpec zero-GPU jump-forward (`W <= 63` via `kont_spec_memo_tree.h`),
 *     and columnar `Super32` NEON exact attention pruning (`d=256` / `d=512`).
 *   - Fail-closed fallback to Exact0ULP under Anti-Trap quarantine, unverified
 *     milestones, cross-tenant mismatch, or DRed retraction.
 *   - Directly `#include`d by CBMC (`dev/proofs/cbmc/epistemic-mmu-escape-c11`).
 */

#ifndef KONTINUUM_EMMU_ESCAPE_H
#define KONTINUUM_EMMU_ESCAPE_H

#include "kont_emmu.h"
#include "kont_emmu_strat.h"
#include "kont_emmu_super32.h"
#include "kont_spec_memo_tree.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint32_t req_weaver_domain;
    uint32_t target_slot_idx;
    uint32_t requested_cognitive_fast; /* 1 = CognitiveFast, 0 = Exact0ULP */
    uint32_t allow_plane_b_escape;
    uint32_t allow_plane_a_jump;
    uint32_t requested_draft_w;        /* clamped to [1..63] via kont_smt_choose_draft_len */
    uint32_t is_moe_model;
    uint32_t moe_k_exp;
    uint32_t moe_uniq_exp;
    uint32_t expected_accept;
    uint64_t b_shared_bytes;
    uint64_t b_expert_bytes;
    uint32_t total_task_tokens;        /* total logical tokens for this turn */
    uint32_t candidate_think_elide;    /* Plane B verified `<think>` elision candidate */
    uint32_t candidate_jump_fwd;       /* Plane A DFA/CopySpec zero-GPU candidate */
    uint32_t prefill_total_tokens;
    uint32_t prefill_reused_tokens;
    uint32_t s32_n_blocks;
    uint32_t s32_n_sink;
    uint32_t s32_n_local;
    float    s32_threshold;
    double   calibrated_raw_decode_tok_s; /* hardware-measured raw neural decode speed */
    double   target_effective_tok_s;      /* e.g. 1200.0 */
} kont_emmu_escape_req_t;

typedef struct {
    uint32_t admitted;
    uint32_t effective_cognitive_fast;
    uint32_t plane_b_used;
    uint32_t plane_a_used;
    uint32_t chosen_draft_w;
    uint32_t think_elided_tokens;
    uint32_t jump_fwd_tokens;
    uint32_t neural_residual_tokens;
    uint32_t prefill_saved_bps;
    uint32_t s32_eligible_blocks;
    uint32_t s32_pruned_blocks;
    uint32_t s32_kept_blocks;
    uint32_t escape_velocity_met;      /* 1 iff effective_task_tok_s >= target */
    uint32_t ghost_hit_found;
    double   raw_emitted_tok_s;
    double   effective_task_tok_s;
    double   ctrl_overhead_us;
} kont_emmu_escape_telemetry_t;

/* --- Single-Source Inline Contract Predicates (Verified by CBMC & Runtime) --- */

static inline uint32_t kont_emmu_agent_effective_fast(uint32_t requested_fast,
                                                      uint32_t quarantined) {
#ifdef MUTANT_PROTO_QUARANTINE_FAST
    (void)quarantined;
    return (requested_fast != 0u) ? 1u : 0u;
#else
    return (requested_fast != 0u && quarantined == 0u) ? 1u : 0u;
#endif
}

static inline int kont_emmu_escape_plane_b_admitted(uint32_t verified_milestone,
                                                    uint32_t quarantined,
                                                    uint32_t dred_clean,
                                                    uint32_t tenant_ok,
                                                    uint32_t effective_fast) {
#ifdef MUTANT_ESC_UNVERIFIED_PLANE_B
    (void)verified_milestone;
    verified_milestone = 1u;
#endif
#ifdef MUTANT_ESC_BYPASS_QUARANTINE
    (void)quarantined;
    quarantined = 0u;
#endif
#ifdef MUTANT_ESC_DRED_DIRTY_PLANE_B
    (void)dred_clean;
    dred_clean = 1u;
#endif
#ifdef MUTANT_ESC_CROSS_TENANT_PLANE_B
    (void)tenant_ok;
    tenant_ok = 1u;
#endif
    return (verified_milestone != 0u &&
            quarantined == 0u &&
            dred_clean != 0u &&
            tenant_ok != 0u &&
            effective_fast != 0u) ? 1 : 0;
}

static inline int kont_emmu_escape_plane_a_admitted(uint32_t dred_clean,
                                                    uint32_t tenant_ok,
                                                    uint32_t draft_w) {
#ifdef MUTANT_ESC_DRAFT_OVER_63
    return (dred_clean != 0u && tenant_ok != 0u && draft_w >= 1u) ? 1 : 0;
#elif defined(MUTANT_ESC_CROSS_TENANT_PLANE_A)
    (void)tenant_ok;
    return (dred_clean != 0u && draft_w >= 1u && draft_w <= KONT_SMT_MAX_DRAFT) ? 1 : 0;
#else
    return (dred_clean != 0u &&
            tenant_ok != 0u &&
            draft_w >= 1u &&
            draft_w <= KONT_SMT_MAX_DRAFT) ? 1 : 0;
#endif
}

static inline uint32_t kont_emmu_escape_residual_tokens(uint32_t total_tokens,
                                                        uint32_t think_elided,
                                                        uint32_t jump_fwd) {
#ifdef MUTANT_ESC_ZERO_RESIDUAL
    uint64_t s = (uint64_t)think_elided + (uint64_t)jump_fwd;
    return (s >= (uint64_t)total_tokens) ? 0u : (total_tokens - (uint32_t)s);
#else
    if (total_tokens == 0u) return 0u;
    uint64_t saved = (uint64_t)think_elided + (uint64_t)jump_fwd;
    if (saved >= (uint64_t)total_tokens) return 1u;
    return total_tokens - (uint32_t)saved;
#endif
}

static inline uint32_t kont_emmu_escape_effective_tok_s_u32(uint32_t raw_tok_s,
                                                            uint32_t total_tokens,
                                                            uint32_t residual_tokens) {
    if (residual_tokens == 0u) return 0u;
    return (uint32_t)(((uint64_t)raw_tok_s * (uint64_t)total_tokens) /
                      (uint64_t)residual_tokens);
}

/* --- Runtime Closed-Loop Execution API --- */

int32_t kont_emmu_escape_execute_turn(kont_emmu_arena_t *arena,
                                      kont_emmu_super32_slab_t *s32_slab,
                                      const uint8_t query_ghost_sig[16],
                                      const float *query_attn_f32,
                                      const kont_emmu_escape_req_t *req,
                                      uint32_t *out_kept_blocks,
                                      kont_emmu_escape_telemetry_t *out_tel);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_ESCAPE_H */
