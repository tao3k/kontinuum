/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 8D Manifold Holographic Spectral Deduplication —
 * Pure-Numeric ARM64 NEON Q4_0 Spectral Quotient Actuator
 * (`csrc/include/kont_idwr_spectral_basis.h`, `REQ-IDWR-70` / `REQ-IDWR-111`).
 *
 * Orthonormal basis `V_r` construction (Cyclic Jacobi PCA + 2-pass MGS) and
 * endogenous self-gating run 100% in Tier-0 Gerbil Scheme (`spectral-basis.ss`,
 * `mesh-runtime.ss`). C executes ONLY Q4_0 zero-copy mmap projection (`C_e = W_e V_r^T`),
 * NEON manifold forward (`y_par = C_e (V_r x)`), and zero-recompute orthogonal upgrade
 * (`y += W_e x_perp`) at Scheme-resolved file offsets (ZERO C GGUF parsing!). */

#ifndef KONT_IDWR_SPECTRAL_BASIS_H
#define KONT_IDWR_SPECTRAL_BASIS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kont_idwr_spectral_bank kont_idwr_spectral_bank_t;

void kont_idwr_spectral_bank_close(kont_idwr_spectral_bank_t *sb);

/* Fast 8D Manifold Forward Pass (ZERO `.gguf` cold expert pages touched!):
 *   1. Shared projection: `z = V_r * x` (`wave_tokens x r`)
 *   2. Compact quotient matmul: `y_par = C_e * z` (`wave_tokens x rows_per_expert`) */
int32_t kont_idwr_spectral_manifold_forward(const kont_idwr_spectral_bank_t *sb,
                                            uint32_t expert_idx,
                                            const float *x_f32,
                                            uint32_t wave_tokens,
                                            float *out_y_par_f32,
                                            float *out_z_f32,
                                            double out_f64_4[4],
                                            uint64_t out_u64_6[6]);

/* Exact Zero-Recompute Orthogonal Residual Upgrade (`y_exact = y_par + W_e * x_perp`)
 * using cached Scheme-resolved `et_file_off` (ZERO C GGUF string scanning!). */
int32_t kont_idwr_spectral_orthogonal_upgrade(const kont_idwr_spectral_bank_t *sb,
                                              const char *gguf_path,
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
