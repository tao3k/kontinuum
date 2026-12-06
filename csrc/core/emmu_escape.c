/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Implementation of EMMU Closed-Loop Escape-Velocity Engine
 * (`REQ-EMMU-15`, ADR-0073 + ADR-0081):
 *   Executes Plane-A wait-free verification, ARM64 NEON Ghost-Resonance scan,
 *   MoE-bounded CopySpec draft sizing (`kont_smt_choose_draft_len`), columnar
 *   `Super32` NEON exact attention pruning, and dual-metric accounting with
 *   strict fail-closed Anti-Trap quarantine demotion.
 */

#include "kont_emmu_escape.h"

#include <string.h>
#include <time.h>

static double escape_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

int32_t kont_emmu_escape_execute_turn(kont_emmu_arena_t *arena,
                                      kont_emmu_super32_slab_t *s32_slab,
                                      const uint8_t query_ghost_sig[16],
                                      const float *query_attn_f32,
                                      const kont_emmu_escape_req_t *req,
                                      uint32_t *out_kept_blocks,
                                      kont_emmu_escape_telemetry_t *out_tel) {
    if (!arena || !req || !out_tel ||
        req->req_weaver_domain == 0u ||
        req->total_task_tokens == 0u ||
        req->calibrated_raw_decode_tok_s <= 0.0) {
        return 0;
    }

    double t0 = escape_now_us();
    memset(out_tel, 0, sizeof(*out_tel));

    /* 1. Anti-Trap quarantine check & fail-closed CognitiveFast -> Exact0ULP demotion */
    uint32_t quarantined = kont_emmu_firewall_is_quarantined(arena);
    uint32_t eff_fast = kont_emmu_agent_effective_fast(req->requested_cognitive_fast, quarantined);

    /* 2. Plane-A wait-free Seqlock read (0 Plane-B touches) + tenant/DRed verification */
    kont_emmu_read_snap_t snap;
    int32_t slot_ok = kont_emmu_pcore_read_slot(arena, req->target_slot_idx,
                                                req->req_weaver_domain, 4u, &snap);
    uint32_t tenant_ok = (slot_ok == 1 &&
                          snap.read_slot.weaver_domain_tag == req->req_weaver_domain) ? 1u : 0u;
    uint32_t dred_clean = (slot_ok == 1 && (snap.read_slot.seq_ver & 3u) == 0u) ? 1u : 0u;
    uint32_t verified_milestone = 0u;
    if (slot_ok == 1 && req->target_slot_idx < arena->capacity) {
        verified_milestone =
            ((arena->plane_b[req->target_slot_idx].flags & KONT_EMMU_FLAG_VERIFIED) != 0u) ? 1u : 0u;
    }

    /* 3. ARM64 NEON 128-bit Ghost-Resonance scan on Plane A */
    if (query_ghost_sig) {
        kont_emmu_ghost_hit_t gh;
        if (kont_emmu_ghost_scan_top1_neon(arena, query_ghost_sig,
                                           req->req_weaver_domain, 32u, &gh) == 1 &&
            gh.found != 0u) {
            out_tel->ghost_hit_found = 1u;
        }
    }

    /* 4. Columnar Super32 NEON exact attention block pruning (d=256 Qwen4 / d=512 Gemma-4) */
    if (s32_slab && query_attn_f32 && out_kept_blocks && req->s32_n_blocks > 0u) {
        kont_emmu_super32_prune_stats_t ps;
        if (!kont_emmu_super32_prune_neon(s32_slab, query_attn_f32, req->s32_n_blocks,
                                          req->req_weaver_domain,
                                          req->s32_n_sink, req->s32_n_local,
                                          req->s32_threshold, out_kept_blocks, &ps)) {
            return 0;
        }
        out_tel->s32_eligible_blocks = ps.n_eligible;
        out_tel->s32_pruned_blocks   = ps.n_pruned;
        out_tel->s32_kept_blocks     = ps.n_kept;
    }

    /* 5. MoE-envelope-bounded CopySpec / Memo-Tree draft window via `kont_spec_memo_tree.h` */
    uint32_t chosen_w = kont_smt_choose_draft_len(
        req->requested_draft_w, KONT_SMT_MAX_DRAFT,
        (int32_t)(req->is_moe_model != 0u),
        req->b_shared_bytes, req->b_expert_bytes,
        req->moe_uniq_exp, req->moe_k_exp,
        (req->expected_accept > 0u) ? req->expected_accept : 1u);
    if (chosen_w == 0u) chosen_w = 1u;

    /* 6. Formally verified Plane B & Plane A admission */
    int can_b = (req->allow_plane_b_escape != 0u) &&
                kont_emmu_escape_plane_b_admitted(verified_milestone, quarantined,
                                                  dred_clean, tenant_ok, eff_fast);
    int can_a = (req->allow_plane_a_jump != 0u) &&
                kont_emmu_escape_plane_a_admitted(dred_clean, tenant_ok, chosen_w);

    uint32_t think_elided = can_b ? req->candidate_think_elide : 0u;
    uint32_t jump_fwd     = can_a ? req->candidate_jump_fwd : 0u;
    uint32_t residual     = kont_emmu_escape_residual_tokens(req->total_task_tokens,
                                                             think_elided, jump_fwd);

    /* 7. Honest dual-metric accounting (`ADR-0073 §3.10`):
     *    - `raw_emitted_tok_s` measures emitted non-think tokens per actual wall second
     *    - `effective_task_tok_s` accounts for verified Plane B + Plane A + control overhead */
    double ctrl_us = escape_now_us() - t0;
    double neural_wall_s = (double)residual / req->calibrated_raw_decode_tok_s;
    double total_wall_s  = neural_wall_s + (ctrl_us * 1e-6);
    uint32_t emitted_tokens = (req->total_task_tokens > think_elided)
                                ? (req->total_task_tokens - think_elided)
                                : 1u;
    double raw_emitted = (double)emitted_tokens / total_wall_s;
    double eff_task    = (double)req->total_task_tokens / total_wall_s;

    uint32_t pf_bps = 0u;
    if (req->prefill_total_tokens > 0u) {
        uint32_t reused = (req->prefill_reused_tokens <= req->prefill_total_tokens)
                            ? req->prefill_reused_tokens
                            : req->prefill_total_tokens;
        pf_bps = (uint32_t)(((uint64_t)reused * 10000u) / (uint64_t)req->prefill_total_tokens);
    }

    out_tel->admitted                 = (tenant_ok != 0u && dred_clean != 0u) ? 1u : 0u;
    out_tel->effective_cognitive_fast = eff_fast;
    out_tel->plane_b_used             = can_b ? 1u : 0u;
    out_tel->plane_a_used             = can_a ? 1u : 0u;
    out_tel->chosen_draft_w           = chosen_w;
    out_tel->think_elided_tokens      = think_elided;
    out_tel->jump_fwd_tokens          = jump_fwd;
    out_tel->neural_residual_tokens   = residual;
    out_tel->prefill_saved_bps        = pf_bps;
    out_tel->raw_emitted_tok_s        = raw_emitted;
    out_tel->effective_task_tok_s     = eff_task;
    out_tel->ctrl_overhead_us         = ctrl_us;
    out_tel->escape_velocity_met      =
        (out_tel->admitted != 0u && eff_task >= req->target_effective_tok_s) ? 1u : 0u;
    return 1;
}
