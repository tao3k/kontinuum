/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Domain-4 Stateless ARM64 NEON Tensor-Math Sidecar
 * (`csrc/include/kont_idwr_neon_sidecar.h`, `REQ-IDWR-114` Wave-9).
 *
 * Physically replaces 5 stateful per-component C shells (`idwr_spectral_basis.c`,
 * `idwr_bitplane_pager.c`, `idwr_predictive_pager.c`, `idwr_zerocopy_dense_router.c`,
 * `idwr_zerocopy_head_and_breath.c` + 4 headers = 9 files / 2,028 lines / 4 opaque
 * C structs) with strictly 4 stateless Domain-4 ARM64 NEON primitives (`0` opaque
 * structs in Domain 4!). Tier-0 Gerbil Scheme owns all metadata, orchestration,
 * Top-K selection, Softmax, SwiGLU, RMSNorm, and `.kbp` / GGUF header parsing.
 */

#ifndef KONT_IDWR_NEON_SIDECAR_H
#define KONT_IDWR_NEON_SIDECAR_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* `kont_idwr_neon_f32_gemm` flags */
#define KONT_NEON_GEMM_TRANS_B   1u
#define KONT_NEON_GEMM_ACCUM     2u
#define KONT_NEON_GEMM_SUB       4u
#define KONT_NEON_GEMM_ROW_NORM2 8u /* C[i] = ||A[i, 0..k-1]||^2 (n == 1) */

/* `kont_idwr_neon_file_quant_matmul` dtypes & flags */
#define KONT_NEON_DTYPE_F32      0u
#define KONT_NEON_DTYPE_Q4_0     2u
#define KONT_NEON_DTYPE_Q8_0     8u
#define KONT_NEON_QM_ACCUM       1u
#define KONT_NEON_QM_TRANS_OUT   2u

/* `kont_idwr_neon_bitplane_op` modes */
#define KONT_NEON_BP_MODE_PLANE0      0u
#define KONT_NEON_BP_MODE_PLANE1_MASK 1u
#define KONT_NEON_BP_MODE_PLANE1_CAND 2u
#define KONT_NEON_BP_MODE_SPLIT       3u

/* `kont_idwr_neon_lm_head_op` modes */
#define KONT_NEON_LM_MODE_EMBD        0u
#define KONT_NEON_LM_MODE_FULL        1u
#define KONT_NEON_LM_MODE_SHORT       2u

/* 1. Stateless ARM64 NEON F32 GEMM: `C = [C +/-] A * op(B)`. */
int32_t kont_idwr_neon_f32_gemm(const float *a_f32, uint32_t a_off,
                                const float *b_f32, uint32_t b_off,
                                uint32_t m, uint32_t n, uint32_t k,
                                uint32_t flags,
                                float *c_f32, uint32_t c_off);

/* 2. Stateless zero-copy `mmap` multi-threaded ARM64 NEON F32 / Q4_0 / Q8_0 matmul. */
int32_t kont_idwr_neon_file_quant_matmul(const char *path,
                                         uint64_t file_off,
                                         uint32_t dtype,
                                         uint64_t n_rows,
                                         uint64_t n_cols,
                                         const float *x_f32,
                                         uint32_t n_toks,
                                         uint32_t row_start,
                                         uint32_t row_count,
                                         uint32_t n_threads,
                                         uint32_t flags,
                                         float *y_f32,
                                         uint32_t y_off);

/* 3. Stateless 16 KiB Bit-Plane op:
 *    - Mode 0..2: ARM64 NEON 2-bit dyadic LUT (`path1` = `.kbp`, `meta_u64` = `hdr_u64_6`).
 *    - Mode 3: lossless `.gguf -> .kbp` split (`path0` = `.gguf`, `path1` = `.kbp`,
 *      `meta_u64[0..2]` = `{file_off, n_rows, n_cols}`, `out_u64_8` = split report). */
int32_t kont_idwr_neon_bitplane_op(uint32_t mode,
                                   const char *path0,
                                   const char *path1,
                                   const uint64_t *meta_u64,
                                   const float *x_f32,
                                   uint32_t wave_tokens,
                                   uint32_t row_start,
                                   uint32_t row_count,
                                   uint32_t mask_or_topk,
                                   const uint32_t *cand_rows_u32,
                                   uint32_t n_threads,
                                   float *io_y_f32,
                                   uint64_t *out_u64_8);

/* 4. Stateless Zero-Copy Embedding Lookup & ARM64 NEON Tiled/Shortlist LM-Head:
 *    `desc_u64_4 = {data_off, hidden_dim, vocab_size, dtype}` (ZERO opaque C struct!).
 *    - Mode 0 (`EMBD`): `in_u32` = `token_ids[arg0]`, `out_f32[arg1]` = embeddings,
 *      `out_f64_4[0..2]` = `{ms, l2, comp_x}`, `out_u64_8[0..5]` = embd metrics.
 *    - Mode 1 (`FULL`): `in_f32` = `hidden_wave[arg0 * H]`, `arg1` = `tile_mb`, `arg2` = `n_threads`.
 *    - Mode 2 (`SHORT`): `in_f32` = `hidden_wave[arg0 * H]`, `arg1` = `start_id`, `arg2` = `count`, `arg3` = `n_threads`. */
int32_t kont_idwr_neon_lm_head_op(const char *gguf_path,
                                  const uint64_t desc_u64_4[4],
                                  uint32_t mode,
                                  uint32_t arg0, uint32_t arg1, uint32_t arg2, uint32_t arg3,
                                  const uint32_t *in_u32,
                                  const float *in_f32,
                                  uint32_t *out_u32,
                                  float *out_f32,
                                  double out_f64_4[4],
                                  uint64_t out_u64_8[8]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_NEON_SIDECAR_H */
