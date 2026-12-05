/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0030 Unified HuggingFace `safetensors` 8-Dtype Codec, Orthogonal
 * `config.json` Parser, MoE Expert Adapter & Serializer Substrate
 * (Quint Spec #38; Lean 4 Theorem 138).
 *
 * Shared single source of truth across PAGED_KV, MLA_LATENT, and SSM_SNAPSHOT
 * safetensors loaders and exporters (eliminating ~900 duplicated LOC).
 */

#ifndef KONT_SAFETENSORS_COMMON_H
#define KONT_SAFETENSORS_COMMON_H

#include "kont_internal.h"

#include <stddef.h>
#include <stdint.h>

/* 1. Orthogonal `config.json` Capability Parsers */
int   kont_st_json_get_u32(const char *json, const char *key, uint32_t *out);
int   kont_st_json_get_f32(const char *json, const char *key, float *out);
int   kont_st_json_get_bool(const char *json, const char *key, uint32_t *out);
int   kont_st_json_get_str(const char *json, const char *key, char *out, size_t cap);
char *kont_st_read_config_json(const char *model_dir);

/* 2. 4-Dtype Safetensors Decode & Canonical 8-Dtype Weight Packing */
int         kont_st_dtype_str_to_kont(const char *s, kont_dtype_t *out);
const char *kont_st_dtype_to_str(kont_dtype_t dt);
float       kont_st_fp8_e4m3_to_f32(uint8_t bits);
int         kont_st_decode_slice_to_f32(float *dst, size_t count, const uint8_t *src,
                                        size_t nbytes, kont_dtype_t src_dt);
int         kont_st_quantize_f32_to_split_soa_q4(const float *src, uint32_t rows,
                                                 uint32_t cols, uint8_t *dst);
int         kont_st_pack_f32_into_wt(kont_weight_tensor_t *wt, const float *f32_src,
                                     uint32_t rows, uint32_t cols, kont_dtype_t target_dt);
int         kont_st_load_raw_slice_into_wt(kont_weight_tensor_t *wt,
                                           const uint8_t *src, size_t nbytes, kont_dtype_t src_dt,
                                           uint32_t rows, uint32_t cols, kont_dtype_t target_dt);
int         kont_st_load_matrix_wt(const kont_hf_shards_t *hs, const char *tname,
                                   kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols,
                                   kont_dtype_t target_dt);
int         kont_st_load_vec_f32(const kont_hf_shards_t *hs, const char *tname,
                                 float *dst, uint32_t len);
int         kont_st_load_moe_expert_wt(const kont_hf_shards_t *hs, uint32_t layer, const char *proj,
                                       kont_weight_tensor_t *wt, uint32_t n_experts,
                                       uint32_t rows_per_exp, uint32_t cols, kont_dtype_t target_dt);

/* 3. Safetensors v1 Directory Binary Serializer (`model.safetensors`) */
typedef struct {
    char     name[160];
    char     dtype[16];
    uint32_t rank;
    size_t   shape[3];
    uint8_t *buf;
    size_t   nbytes;
} kont_st_wr_entry_t;

int kont_st_wr_push_vec_f32(kont_st_wr_entry_t *arr, size_t *ne, const char *name,
                            const float *src, uint32_t len);
int kont_st_wr_push_mat(kont_st_wr_entry_t *arr, size_t *ne, const char *name,
                        const float *src, uint32_t rows, uint32_t cols, kont_dtype_t dt);
int kont_st_wr_push_mat3d(kont_st_wr_entry_t *arr, size_t *ne, const char *name,
                          const float *src, uint32_t d0, uint32_t d1, uint32_t d2, kont_dtype_t dt);
int kont_st_wr_push_raw(kont_st_wr_entry_t *arr, size_t *ne, const char *name,
                        const char *dtype_str, uint32_t rank, const size_t shape[3],
                        uint8_t *owned_buf, size_t nbytes);
int kont_st_wr_flush_and_free(const char *out_dir, kont_st_wr_entry_t *entries, size_t ne, int ok);

/* 4. Unified Model-Blind Table-Driven HF Safetensors Loader (P2) */
#define KONT_ST_PROFILE_REQ_SSM (1u << 0)
struct kont_weight_binding_table_fwd;
kont_model_t *kont_load_hf_dir_profile(const char *model_dir,
                                       kont_dtype_t target_dtype,
                                       uint32_t tokens_per_block,
                                       uint32_t require_flags);

#endif /* KONT_SAFETENSORS_COMMON_H */
