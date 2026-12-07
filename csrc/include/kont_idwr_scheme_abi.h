/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure-Numeric Zero-String Scheme->C ABI Boundary (`csrc/include/kont_idwr_scheme_abi.h`,
 * `REQ-IDWR-102`).
 *
 * All constants, slot indices, and wire strides are auto-generated from Scheme
 * S-expressions via `compiler/abi/c-ast.ss` (`dev/codegen/idwr-scheme-abi-gen.ss` ->
 * `kont_idwr_scheme_abi_gen.h`). Every entrypoint below accepts ONLY typed numeric
 * wire tables resolved in AOT-compiled Gerbil Scheme (`:std/encoding/json`,
 * POO `Record` Contracts, and compiled Gambit-C binary header scanners) so C stays
 * strictly inside the hardware/OS/SIMD actuator boundary with ZERO string parsing.
 */

#ifndef KONT_IDWR_SCHEME_ABI_H
#define KONT_IDWR_SCHEME_ABI_H

#include <stddef.h>
#include <stdint.h>

#include "kont_idwr_scheme_abi_gen.h"
#include "kont_idwr_head.h"
#include "kont_idwr_dense_router.h"
#include "kont_idwr_bitplane.h"
#include "kont_idwr_spectral_basis.h"
#include "kont_qwen4_engine.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Wave 1.1: Zero-string OpenJev-4B safetensors loader driven by Scheme JSON header table.
 *   `spans_u64` has `n_tensors * 2` entries: `(byte_off, byte_len)` relative to `data_base_off`
 *   in canonical slot order `0..29` (`KONT_IDWR_OJ_TENSOR_COUNT`). */
kont_openjev_head_t *kont_openjev_head_open_table(const char *safetensors_path,
                                                  uint64_t data_base_off,
                                                  const uint64_t *spans_u64,
                                                  uint32_t n_tensors);

/* Wave 1.2a: Zero-string Sparse-MoE pager loader driven by Scheme GGUF binary index.
 *   `rows_u64` has `n_tensors * KONT_IDWR_GGUF_ROW_U64_WORDS` entries per tensor:
 *     [0] = (uint64_t)(uint32_t)layer_idx | ((uint64_t)stratum << 32)
 *     [1] = (uint64_t)n_experts           | ((uint64_t)role    << 32)
 *     [2] = (uint64_t)ggml_type           | ((uint64_t)dim0    << 32)
 *     [3] = (uint64_t)dim1
 *     [4] = absolute byte_off
 *     [5] = byte_len */
kont_idwr_sparse_pager_t *kont_idwr_sparse_pager_open_table(const char *gguf_path,
                                                            const char *kidx_path,
                                                            uint32_t hot_expert_cap_mb,
                                                            uint32_t ple_cap_mb,
                                                            const uint64_t *rows_u64,
                                                            uint32_t n_tensors,
                                                            double *out_open_us,
                                                            uint32_t *out_kidx_hit);

/* Wave 1.2b: Zero-string Dense Router loader driven by Scheme GGUF binary index.
 *   `layers_u64` has `total_layers * KONT_IDWR_ZDR_LAYER_U64_WORDS` entries:
 *     for each of 4 slots (router, sh_gate, sh_up, sh_down):
 *       [0]=abs_file_off, [1]=byte_len, [2]=dim0|(dim1<<32), [3]=dtype|(present<<32)
 *     [16]=layer_dense_bytes */
kont_idwr_zc_dense_router_t *kont_idwr_zc_dense_router_open_table(const char *gguf_path,
                                                                  uint32_t total_layers,
                                                                  uint64_t total_dense_bytes,
                                                                  const uint64_t *layers_u64);

/* Wave 1.2c: Zero-string Embd + LM-Head loader driven by Scheme GGUF binary index.
 *   `pair_u64_10` has `KONT_IDWR_ZCH_PAIR_U64_WORDS` (10) entries:
 *     [0..4] embd: (abs_off, hidden_dim, vocab_size, dtype, present)
 *     [5..9] head: (abs_off, hidden_dim, vocab_size, dtype, present) */
kont_idwr_zc_embd_head_t *kont_idwr_zc_embd_head_open_table(const char *gguf_path,
                                                            const uint64_t pair_u64_10[10]);

/* Wave 1.2d: Zero-string Bit-Plane Q4_0 splitter at Scheme-resolved file offset. */
int32_t kont_idwr_bitplane_split_at_offset(const char *gguf_path,
                                           uint64_t file_off,
                                           uint64_t n_rows,
                                           uint64_t n_cols,
                                           const char *kbp_path,
                                           uint64_t out_u64_8[8]);

/* Wave 1.2e / Wave 6 (`REQ-IDWR-111`): Zero-string Spectral Basis Q4_0 quotient projector.
 *   Scheme computes orthonormal `vr_f32` (`rank_r x H`) via pure-Scheme Cyclic Jacobi PCA
 *   and supplies `meta_u64_10[5..9]` = `(abs_off, dim0=H, dim1=R_exp_full, dim2=E_tot, dtype=2)`. */
kont_idwr_spectral_bank_t *kont_idwr_spectral_bank_build_at_offsets(const char *gguf_path,
                                                                    const uint64_t meta_u64_10[10],
                                                                    const float *vr_f32,
                                                                    uint32_t rank_r,
                                                                    uint32_t n_experts_build,
                                                                    uint32_t rows_per_expert,
                                                                    double out_f64_4[4],
                                                                    uint64_t out_u64_6[6]);

/* Wave 2: Pure-numeric Qwen4 config wire validator driven by Scheme `:std/encoding/json`
 * + POO `Record` Contract (replaces 122-line hand-rolled C JSON parser on Scheme path). */
int32_t kont_qwen4_config_from_wire(const uint32_t u32_25[KONT_IDWR_QWEN4_WIRE_U32_WORDS],
                                    int64_t eos_id,
                                    uint64_t ple_seed,
                                    float rms_eps,
                                    float rope_theta,
                                    const uint8_t *layer_is_qsa,
                                    uint32_t layer_is_qsa_len,
                                    kont_qwen4_config_t *out);

/* REQ-IDWR-105: Razor-Thin Atomic Hardware Actuator Primitives for Scheme Wavefront Runtime.
 * ALL planning, superblock grouping, async prefetch lookahead, 4D early-exit, continuation
 * resume, 6D CEGAR micro-slice gather/scatter, Lyapunov fixed-point probing, and CBF policy
 * run 100% in Scheme (`scheme-wavefront-runtime.ss`, `cegar-microslice-cbf.ss`,
 * `plas-epistemic-wavefront.ss`). C provides ONLY single-CommandBuffer Metal 3 AMX dispatch,
 * E-core async mmap bank submission/wait, and activation buffer DMA/memcpy I/O! */
int32_t kont_slda_hw_bank_submit(kont_idwr_spine_lda_wavefront_t *ew,
                                 uint32_t bank, uint32_t layer_idx,
                                 const uint32_t *cold_eids, uint32_t n_cold,
                                 uint32_t drop_old, uint32_t unmap_only);
int32_t kont_slda_hw_bank_wait(kont_idwr_spine_lda_wavefront_t *ew, uint32_t bank);
uint32_t kont_slda_hw_spine_strata(const kont_idwr_spine_lda_wavefront_t *ew,
                                   uint32_t layer_idx, uint32_t slot_idx);
int32_t kont_slda_hw_act_io(kont_idwr_spine_lda_wavefront_t *ew,
                            uint32_t op, uint32_t active_tokens, uint32_t parity,
                            float *buf_f32, uint32_t buf_cap,
                            double out_f64_1[1], uint64_t out_u64_3[3]);
uint32_t kont_slda_hw_wave_epoch_bump(kont_idwr_spine_lda_wavefront_t *ew);
int32_t kont_slda_hw_dispatch_superblock(kont_idwr_spine_lda_wavefront_t *ew,
                                         uint32_t start_layer, uint32_t n_layers_s,
                                         uint32_t active_tokens, uint32_t k_disp,
                                         uint32_t in_parity, uint32_t layer_stride,
                                         const uint32_t *plan_meta_u32,
                                         const uint32_t *packed_ids_u32,
                                         const float *packed_wts_f32,
                                         double out_f64_1[1], uint64_t out_u64_3[3]);
int32_t kont_slda_hw_dispatch_mixed_layer(kont_idwr_spine_lda_wavefront_t *ew,
                                          uint32_t layer_idx, uint32_t bank_gb,
                                          uint32_t active_tokens, uint32_t k_disp,
                                          uint32_t in_parity, uint32_t layer_stride,
                                          const uint32_t *plan_meta_u32,
                                          const uint32_t *packed_ids_u32,
                                          const float *packed_wts_f32,
                                          double out_f64_1[1], uint64_t out_u64_3[3]);

/* REQ-IDWR-107: Razor-Thin Atomic OS / Metal Sidecar Primitives (`idwr_os_sidecar.c`).
 * Zero scheduling loops, zero pthreads, zero cache policies — Scheme is the Tier-0 foundation! */
typedef struct kont_idwr_os_nocopy_pair kont_idwr_os_nocopy_pair_t;

int32_t  kont_idwr_os_span_mmap(kont_idwr_sparse_pager_t *pager,
                                uint32_t layer_idx, uint32_t eid,
                                uint64_t out_u64_7[7]);
uint64_t kont_idwr_os_span_op(int32_t fd, uint64_t map_ptr_u64, uint64_t map_len,
                              uint64_t file_off, uint64_t byte_len, uint64_t page_size,
                              uint32_t op);
kont_idwr_os_nocopy_pair_t *kont_idwr_os_nocopy_pair_open(uint32_t slot_bytes,
                                                          uint32_t l1_slab_bytes,
                                                          uint64_t out_u64_4[4]);
void     kont_idwr_os_nocopy_pair_close(kont_idwr_os_nocopy_pair_t *p);
int32_t  kont_idwr_os_nocopy_load_expert(kont_idwr_sparse_pager_t *pager,
                                         uint32_t layer_idx, uint32_t eid,
                                         kont_idwr_os_nocopy_pair_t *pair,
                                         uint32_t slot_idx, uint32_t dst_off,
                                         uint64_t out_u64_2[2]);
int32_t  kont_idwr_os_nocopy_slot_xfer(kont_idwr_os_nocopy_pair_t *pair,
                                       uint32_t slot_idx, uint32_t dst_off,
                                       uint32_t slab_off, uint32_t n_bytes,
                                       uint32_t to_slot);

/* REQ-IDWR-108: Unified Capability-Oriented Native Sidecar Query (`idwr_os_sidecar.c`).
 * Single ABI entrypoint across native Darwin Mach VM, POSIX VM, and Objective-C Metal
 * telemetry so new Scheme components compose native capabilities with ZERO new FFI! */
int32_t  kont_idwr_sidecar_cap_query(uint32_t domain,
                                     uint32_t op,
                                     uint64_t arg0,
                                     uint64_t out_u64_8[KONT_IDWR_SIDECAR_CAP_OUT_U64_WORDS]);
int32_t  kont_idwr_os_flock_acquire(const char *path);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_SCHEME_ABI_H */
