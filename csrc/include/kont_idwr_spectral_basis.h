/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 8D Manifold Holographic Spectral Deduplication —
 * Zero-Calibration Router-Manifold Shared Orthonormal Basis `V_r` + Compact
 * Per-Expert Spectral Quotient `C_e = W_e V_r^T` + Exact Zero-Recompute
 * Orthogonal Residual Upgrade `W_e x = C_e (V_r x) + W_e (x - V_r^T V_r x)`
 * (`csrc/include/kont_idwr_spectral_basis.h`, `REQ-IDWR-70`). */

#ifndef KONT_IDWR_SPECTRAL_BASIS_H
#define KONT_IDWR_SPECTRAL_BASIS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kont_idwr_spectral_bank kont_idwr_spectral_bank_t;

/* Extract a zero-calibration orthonormal shared spectral basis `V_r` (`r x H`)
 * directly from the layer's real F32 router weight matrix (`router_tensor_name`)
 * via Cyclic Jacobi eigendecomposition + Modified Gram-Schmidt, project
 * `n_experts_build` real Q4_0 experts (`exps_tensor_name`) into compact spectral
 * quotients `C_e = W_e V_r^T` (`rows_per_expert x r`), and immediately release
 * the raw `.gguf` mapping via `MADV_DONTNEED + munmap`.
 * `out_f64_4 = {build_ms, ortho_max_err, basis_energy_pct, coeff_compression_x}`.
 * `out_u64_6 = {rank_r, hidden_dim, rows_per_expert, n_experts_built,
 *               per_expert_fp16_kb, per_expert_q4_0_kb}`. */
kont_idwr_spectral_bank_t *kont_idwr_spectral_bank_build(const char *gguf_path,
                                                         const char *router_tensor_name,
                                                         const char *exps_tensor_name,
                                                         uint32_t rank_r,
                                                         uint32_t n_experts_build,
                                                         uint32_t rows_per_expert,
                                                         double out_f64_4[4],
                                                         uint64_t out_u64_6[6]);

/* Online Session-Context Spectral Basis: extracts orthonormal `V_r` directly from
 * live session prefix activations `ctx_x_f32` (`n_ctx_tokens x H`, `0` offline calibration!)
 * and projects `n_experts_build` real Q4_0 experts into compact `C_e = W_e V_r^T`. */
kont_idwr_spectral_bank_t *kont_idwr_spectral_bank_build_from_context(
    const char *gguf_path,
    const char *exps_tensor_name,
    const float *ctx_x_f32,
    uint32_t n_ctx_tokens,
    uint32_t rank_r,
    uint32_t n_experts_build,
    uint32_t rows_per_expert,
    double out_f64_4[4],
    uint64_t out_u64_6[6]);

/* Quantization-agnostic Basis-Only Online Session-Context Spectral Basis `V_r`
 * (ZERO disk I/O! Works identically for IQ4_XS Qwen4-35B, Q4_0 Gemma-4-26B, or
 * any future weight format to power `kont_idwr_endogenous_self_gate`). */
kont_idwr_spectral_bank_t *kont_idwr_spectral_bank_build_basis_only(
    const float *ctx_x_f32,
    uint32_t n_ctx_tokens,
    uint32_t hidden_dim,
    uint32_t rank_r,
    double out_f64_4[4],
    uint64_t out_u64_6[6]);

void kont_idwr_spectral_bank_close(kont_idwr_spectral_bank_t *sb);

/* Read-only zero-copy accessor to orthonormal basis `V_r` for endogenous self-gating. */
int32_t kont_idwr_spectral_bank_raw_vr(const kont_idwr_spectral_bank_t *sb,
                                       const float **out_vr,
                                       uint32_t *out_rank_r,
                                       uint32_t *out_hidden_dim);

/* Fast 8D Manifold Forward Pass (ZERO `.gguf` cold expert pages touched!):
 *   1. Shared projection: `z = V_r * x` (`wave_tokens x r`, reusable across all experts!)
 *   2. Compact quotient matmul: `y_par = C_e * z` (`wave_tokens x rows_per_expert`)
 * `out_f64_4 = {wall_ms, gflops, y_par_l2, basis_proj_ms}`.
 * `out_u64_6 = {expert_idx, wave_tokens, rows_per_expert, rank_r,
 *               gguf_cold_bytes_touched(0), nan_inf}`. */
int32_t kont_idwr_spectral_manifold_forward(const kont_idwr_spectral_bank_t *sb,
                                            uint32_t expert_idx,
                                            const float *x_f32,
                                            uint32_t wave_tokens,
                                            float *out_y_par_f32,
                                            float *out_z_f32,
                                            double out_f64_4[4],
                                            uint64_t out_u64_6[6]);

/* Exact Zero-Recompute Orthogonal Residual Upgrade (`y_exact = y_par + W_e * x_perp`):
 *   Computes `x_perp = x - V_r^T * z` ONLY for CEGAR dirty slots in `dirty_mask_u32`,
 *   maps ONLY expert `expert_idx` zero-copy from `.gguf` (`PROT_READ|MAP_SHARED`,
 *   `0 B MAP_ANON`), computes `dY = W_e * x_perp`, accumulates `io_y_f32 += dY`
 *   in-place with ZERO manifold recomputation, then releases `.gguf` immediately!
 * `out_f64_4 = {wall_ms, ortho_x_ratio, upgraded_l2, gflops}`.
 * `out_u64_6 = {dirty_slots, clean_slots, gguf_bytes_streamed,
 *               manifold_recompute_ops(0), anon_slab_bytes(0), nan_inf}`. */
int32_t kont_idwr_spectral_orthogonal_upgrade(const kont_idwr_spectral_bank_t *sb,
                                              const char *gguf_path,
                                              const char *exps_tensor_name,
                                              uint32_t expert_idx,
                                              const float *x_f32,
                                              const float *z_f32,
                                              uint32_t dirty_mask_u32,
                                              uint32_t wave_tokens,
                                              float *io_y_f32,
                                              double out_f64_4[4],
                                              uint64_t out_u64_6[6]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_SPECTRAL_BASIS_H */
