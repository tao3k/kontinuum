/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: Endogenous Self-Gated 8D Epistemic Controller —
 * Eliminates Standalone Auxiliary Router RAM (`0 B`) via Per-Token Principal-Angle
 * Orthogonal Escape `sin(theta_b) = ||x_b - V_r^T V_r x_b|| / ||x_b||` +
 * Normalized Shannon Router Entropy `H_hat_b` (`csrc/include/kont_idwr_endogenous_gate.h`,
 * `REQ-IDWR-71`, 200-Mutant Grand Milestone!). */

#ifndef KONT_IDWR_ENDOGENOUS_GATE_H
#define KONT_IDWR_ENDOGENOUS_GATE_H

#include "kont_idwr_spectral_basis.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Evaluate the Endogenous 8D Self-Gate across a live token wave (`wave_tokens <= 32`)
 * with ZERO auxiliary model RAM (`aux_router_ram_mb == 0`):
 *   - Computes per-token orthogonal escape `esc_b = ||x_b - V_r^T (V_r x_b)|| / ||x_b||`
 *   - Computes per-token normalized Shannon entropy `ent_b` of real GGUF router weights
 *   - Combines `risk_b = 0.65 * esc_b + 0.35 * ent_b`
 *   - Emits automatic `dirty_mask_u32` (bit `b` set iff `esc_b >= esc_thresh` or `risk_b >= risk_thresh`)
 *     plus endogenous wave confidence `conf_milli in [0..1000]` directly replacing `OpenJev-4B`!
 * `out_per_tok_esc_f32` (optional, len >= wave_tokens): per-token `sin(theta_b)`.
 * `out_f64_4 = {wall_us, mean_escape, max_escape, mean_router_entropy}`.
 * `out_u64_8 = {dirty_mask_u32, n_dirty_flagged, n_clean_passed, endo_conf_milli,
 *               early_exit_admitted, aux_router_ram_mb(0), anon_slab_bytes(0), nan_inf}`. */
int32_t kont_idwr_endogenous_self_gate(const kont_idwr_spectral_bank_t *sb,
                                       const float *x_f32,
                                       const float *router_wts_b_k,
                                       uint32_t wave_tokens,
                                       uint32_t k_max,
                                       uint32_t escape_thresh_milli,
                                       uint32_t risk_thresh_milli,
                                       uint32_t exit_conf_thresh_milli,
                                       float *out_per_tok_esc_f32,
                                       double out_f64_4[4],
                                       uint64_t out_u64_8[8]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_ENDOGENOUS_GATE_H */
