/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: CEGAR Counterexample Micro-Slice Surgical Tail Escalation,
 * Async Parked Continuation Frame, Empirical Discrete Lyapunov Contraction Gate,
 * and Control-Barrier Function (CBF) Dual-Model Co-Residency
 * (`csrc/include/kont_idwr_cegar_cbf.h`, `REQ-IDWR-67`). */

#ifndef KONT_IDWR_CEGAR_CBF_H
#define KONT_IDWR_CEGAR_CBF_H

#include "kont_idwr_head.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Park a live GPU early-exit activation wave `[wave_tokens * hidden_dim]` into
 * a compact host Continuation Frame so GPU buffers & Tier-0 Spine are freed for
 * slow formal verification (`sysml -strict` / `cbmc`) or co-resident models.
 * `out_meta_u64_4 = {parked_layer, parity, fp32_frame_bytes, fp16_equiv_bytes}`. */
int32_t kont_idwr_continuation_park(kont_idwr_spine_lda_wavefront_t *ew,
                                    uint32_t parked_layer,
                                    uint32_t parity,
                                    float *out_frame_f32,
                                    uint32_t frame_cap,
                                    uint64_t out_meta_u64_4[4]);

/* CEGAR Counterexample Micro-Slice Surgical Tail Escalation (`B -> B_bad`):
 *   - Extracts ONLY the `B_bad = popcount(dirty_mask_u32)` counterexample token
 *     slots from `parked_frame_f32` and `(eids_l_b_k, wts_l_b_k)`.
 *   - Dispatches ONLY `B_bad` rows across tail `[start_layer .. end_layer-1]` on
 *     Metal 3 AMX (cutting cold expert union faults and GPU work proportionally).
 *   - Merges upgraded dirty rows back into `out_merged_f32`, leaving all
 *     `B - B_bad` clean verified slots `0 ppm` bit-exact frozen!
 * `cfg_u32_9 = {k_max, k_min, tau_milli, max_cold, align_mode,
 *               start_layer, end_layer, release_cold_after, full_wave_tokens}`.
 * `out_f64_6 = {wall_ms, gpu_ms, wait_ms, dirty_l2, clean_max_diff_ppm, dirty_tok_s}`.
 * `out_u64_12 = {layers_exec, dirty_slots, clean_slots, cold_mmaps, spine_hits,
 *                superblock_cbs, peak_phys_mb, peak_mtl_mb, anon_bytes,
 *                raw_cold_demand, parked_frame_kb, nan_inf}`. */
int32_t kont_idwr_cegar_microslice_resume(kont_idwr_spine_lda_wavefront_t *ew,
                                          const float *parked_frame_f32,
                                          uint32_t dirty_mask_u32,
                                          const uint32_t *eids_l_b_k,
                                          const float *wts_l_b_k,
                                          const uint32_t cfg_u32_9[9],
                                          float *out_merged_f32,
                                          uint32_t out_cap,
                                          double out_f64_6[6],
                                          uint64_t out_u64_12[12]);

/* Empirical Discrete Lyapunov Contraction Gate on hot resident superblock
 * `[loop_start .. loop_end-1]`: evaluates damped fixed-point iteration
 *   `h^(t+1) = (1 - gamma) * h^(t) + gamma * F_hot(h^(t))`
 * on the `B_bad` dirty slots, measures exact contraction ratio `rho = ||d2|| / ||d1||`,
 * and triggers automatic fallback to CEGAR tail escalation whenever `rho >= rho_max`.
 * `cfg_u32_11 = {k_max, k_min, tau_milli, max_cold, align_mode, loop_start,
 *                loop_end, max_iters, damping_milli, rho_max_milli, release_cold}`.
 * `out_f64_6 = {wall_ms, gpu_ms, delta1_norm, delta2_norm, rho_ratio, rel_step_d1}`.
 * `out_u64_6 = {iters_run, contracted_admitted, fallback_to_tail, cold_mmaps,
 *               dirty_slots, nan_inf}`. */
int32_t kont_idwr_lyapunov_loop_probe(kont_idwr_spine_lda_wavefront_t *ew,
                                      const float *parked_frame_f32,
                                      uint32_t dirty_mask_u32,
                                      const uint32_t *eids_l_b_k,
                                      const float *wts_l_b_k,
                                      const uint32_t cfg_u32_11[11],
                                      double out_f64_6[6],
                                      uint64_t out_u64_6[6]);

/* Control-Barrier Function (CBF) Dynamic Residency Barrier Controller:
 *   Enforces `h(x) = barrier_limit_mb - sum_working_set_mb >= 0` before admitting
 *   a co-resident big model. If `mtl_before + incoming_est_mb > barrier_limit_mb`,
 *   automatically triggers Elastic Spine Breathing (`2/L -> 1/L -> 0/L`) under
 *   ADR-0074 Tri-Domain QSBR (`0.00 MiB` leak) to restore `h(x) >= 0`.
 * `out_u64_8 = {admitted, breathed_steps, mtl_before_mb, mtl_after_mb,
 *               projected_total_mb, barrier_limit_mb, phys_after_mb, headroom_after_mb}`. */
int32_t kont_idwr_cbf_admit_or_breathe(kont_idwr_spine_lda_wavefront_t *ew_parked,
                                       uint32_t incoming_est_mb,
                                       uint32_t barrier_limit_mb,
                                       uint32_t min_headroom_mb,
                                       uint64_t out_u64_8[8]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_CEGAR_CBF_H */
