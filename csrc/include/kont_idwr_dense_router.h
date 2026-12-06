/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: Zero-Copy Layer-Streaming Dense Skeleton + Real GGUF
 * F32 NEON Router & Shared-Expert FFN (`csrc/include/kont_idwr_dense_router.h`,
 * `REQ-IDWR-66`). */

#ifndef KONT_IDWR_DENSE_ROUTER_H
#define KONT_IDWR_DENSE_ROUTER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kont_idwr_zc_dense_router kont_idwr_zc_dense_router_t;

kont_idwr_zc_dense_router_t *kont_idwr_zc_dense_router_open(const char *gguf_path,
                                                            uint32_t total_layers);
void kont_idwr_zc_dense_router_close(kont_idwr_zc_dense_router_t *dr);

/* Streams ALL `total_layers` one layer at a time via zero-copy `PROT_READ|MAP_SHARED`
 * (`MADV_DONTNEED + munmap` per layer, `0 B` MAP_ANON weight copy):
 *   - Runs real F32 ARM64 NEON Router (`blk.L.ffn_gate_inp.weight`) -> exact Softmax
 *     Top-`k_max` expert IDs & probabilities straight from real GGUF weights!
 *   - Runs real `Q8_0` (Qwen4-35B `shexp`) / `Q4_0` (Gemma-4-26B shared FFN) residual!
 *   - Tracks exact peak single-layer dense window (MiB) vs total dense skeleton (MiB). */
int32_t kont_idwr_zc_dense_router_run_all(kont_idwr_zc_dense_router_t *dr,
                                          const float *emb_wave_f32,
                                          uint32_t wave_tokens,
                                          uint32_t k_max,
                                          uint32_t *out_eids_l_b_k,
                                          float *out_wts_l_b_k,
                                          float *out_hidden_f32,
                                          uint32_t out_hidden_cap,
                                          double out_f64_6[6],
                                          uint64_t out_u64_10[10]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_DENSE_ROUTER_H */
