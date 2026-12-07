/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 5D Precision Bit-Plane 16 KiB Physical OS Page Split (`.kbp`)
 * & Strict Bilinear Zero-Recompute Residual Upgrade (`csrc/include/kont_idwr_bitplane.h`,
 * `REQ-IDWR-68`).
 *
 * Algebraically decomposes every GGML Q4_0 weight `w = d * (q - 8)` (`q = 4*h + l`)
 * losslessly with ZERO storage bloat (`10B + 8B = 18B`) across strictly disjoint
 * 16 KiB OS-page-aligned file segments:
 *   - Plane-0 (`10B/32w`, 55.6% pages): `d` + high 2-bit `h` -> `w0 = d*(4*h - 6.5)`
 *   - Plane-1 (`8B/32w`,  44.4% pages): low 2-bit `l`        -> `dw = d*(l - 1.5)`
 * Exact IEEE-754 dyadic identity: `w0 + dw == w`, hence `W*x = W0*x + dW1*x`
 * with `0` Plane-0 recomputation and `<= 1 ppm` BIT-EXACT parity vs monolithic Q4_0! */

#ifndef KONT_IDWR_BITPLANE_H
#define KONT_IDWR_BITPLANE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kont_idwr_bitplane_pager kont_idwr_bitplane_pager_t;

/* Losslessly split a real GGML Q4_0 tensor from `gguf_path` into a 16 KiB
 * OS-page-aligned `.kbp` file (`Plane-0` and `Plane-1` in separate 16 KiB segments).
 * `out_u64_8 = {n_rows, n_cols, src_q4_0_bytes, plane0_off, plane0_bytes,
 *               plane1_off, plane1_bytes, os_page_size}`. */
int32_t kont_idwr_bitplane_split_gguf_tensor(const char *gguf_path,
                                             const char *tensor_name,
                                             const char *kbp_path,
                                             uint64_t out_u64_8[8]);

/* Open `.kbp` mapping ONLY `Plane-0` via `PROT_READ | MAP_SHARED` (`0 B MAP_ANON`).
 * `Plane-1` remains completely unmapped (`0` resident pages) until upgraded! */
kont_idwr_bitplane_pager_t *kont_idwr_bitplane_open(const char *kbp_path);
void kont_idwr_bitplane_close(kont_idwr_bitplane_pager_t *bp);

/* Read-only zero-copy accessor for sibling modules (e.g. 5D Top-K refinement). */
int32_t kont_idwr_bitplane_raw_info(const kont_idwr_bitplane_pager_t *bp,
                                    int *out_fd,
                                    const uint8_t **out_plane0_ptr,
                                    uint64_t *out_n_rows,
                                    uint64_t *out_n_cols,
                                    uint64_t *out_plane1_off,
                                    uint64_t *out_plane1_bytes);

/* Coarse Pass (`Plane-0` ONLY, `Plane-1` unmapped = 0 bytes!):
 * Computes `out_y0_f32[b, r] = (W0 * x[b])[r]` for `b in [0..wave_tokens-1]`,
 * `r in [row_start .. row_start+row_count-1]` using multi-threaded ARM64 NEON.
 * `out_f64_4 = {wall_ms, gflops, eff_bw_gb_s, y0_l2}`.
 * `out_u64_6 = {row_count, wave_tokens, plane0_mapped_bytes, plane1_mapped_bytes(0),
 *               anon_slab_bytes(0), nan_inf}`. */
int32_t kont_idwr_bitplane_matmul_plane0(kont_idwr_bitplane_pager_t *bp,
                                         const float *x_f32,
                                         uint32_t wave_tokens,
                                         uint32_t row_start,
                                         uint32_t row_count,
                                         uint32_t n_threads,
                                         float *out_y0_f32,
                                         double out_f64_4[4],
                                         uint64_t out_u64_6[6]);

/* Strict Bilinear Zero-Recompute Residual Upgrade (`Plane-1` on-demand):
 * Maps `Plane-1` zero-copy (`PROT_READ|MAP_SHARED`), computes ONLY `dW1 * x[b]`
 * for dirty slots in `dirty_mask_u32`, accumulates `io_y_f32[b, r] += dW1 * x[b]`
 * in-place with ZERO recomputation of `W0 * x`, then immediately releases `Plane-1`
 * via `MADV_DONTNEED + munmap`!
 * `out_f64_4 = {wall_ms, gflops, eff_bw_gb_s, upgraded_l2}`.
 * `out_u64_6 = {dirty_slots, clean_slots, plane1_bytes_streamed,
 *               plane0_recompute_ops(0), anon_slab_bytes(0), nan_inf}`. */
int32_t kont_idwr_bitplane_upgrade_plane1(kont_idwr_bitplane_pager_t *bp,
                                          const float *x_f32,
                                          uint32_t dirty_mask_u32,
                                          uint32_t wave_tokens,
                                          uint32_t row_start,
                                          uint32_t row_count,
                                          uint32_t n_threads,
                                          float *io_y_f32,
                                          double out_f64_4[4],
                                          uint64_t out_u64_6[6]);

/* Exact monolithic GGML Q4_0 reference matmul directly on `gguf_path` (`PROT_READ|MAP_SHARED`)
 * for ground-truth cosine similarity & `<= 1 ppm` BIT-EXACT algebraic verification.
 * `out_f64_2 = {wall_ms, ref_l2}`. */
int32_t kont_idwr_bitplane_ref_q4_0_matmul(const char *gguf_path,
                                           const char *tensor_name,
                                           const float *x_f32,
                                           uint32_t wave_tokens,
                                           uint32_t row_start,
                                           uint32_t row_count,
                                           uint32_t n_threads,
                                           float *out_yref_f32,
                                           double out_f64_2[2]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_BITPLANE_H */
