/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0030 Unified HuggingFace `safetensors` 8-Dtype Codec, Orthogonal
 * `config.json` Parser, MoE Expert Adapter & Serializer Substrate
 * (Quint Spec #38; Lean 4 Theorem 138).
 */

#include "safetensors_common.h"
#include "kont_container_bounds.h"

#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * 1. Orthogonal `config.json` Capability Parsers (Strict Key-Colon Guard)
 * ========================================================================= */

static const char *st_json_find_value(const char *json, const char *key) {
    if (!json || !key || !key[0]) return NULL;
    char needle[96];
    int nlen = snprintf(needle, sizeof(needle), "\"%s\"", key);
    if (nlen <= 2 || (size_t)nlen >= sizeof(needle)) return NULL;
    const char *p = json;
    while ((p = strstr(p, needle)) != NULL) {
        const char *q = p + (size_t)nlen;
        while (*q == ' ' || *q == '\t' || *q == '\n' || *q == '\r') ++q;
        if (*q == ':') {
            ++q;
            while (*q == ' ' || *q == '\t' || *q == '\n' || *q == '\r') ++q;
            return q;
        }
        p += (size_t)nlen;
    }
    return NULL;
}

int kont_st_json_get_u32(const char *json, const char *key, uint32_t *out) {
    if (!out) return 0;
    const char *v = st_json_find_value(json, key);
    if (!v || *v < '0' || *v > '9') return 0;
    char *end = NULL;
    unsigned long long parsed = strtoull(v, &end, 10);
    if (!end || end == v || parsed > (unsigned long long)UINT32_MAX) return 0;
    *out = (uint32_t)parsed;
    return 1;
}

int kont_st_json_get_f32(const char *json, const char *key, float *out) {
    if (!out) return 0;
    const char *v = st_json_find_value(json, key);
    if (!v) return 0;
    char *end = NULL;
    double parsed = strtod(v, &end);
    if (!end || end == v || !isfinite(parsed)) return 0;
    *out = (float)parsed;
    return 1;
}

int kont_st_json_get_bool(const char *json, const char *key, uint32_t *out) {
    if (!out) return 0;
    const char *v = st_json_find_value(json, key);
    if (!v) return 0;
    if (strncmp(v, "true", 4) == 0)  { *out = 1u; return 1; }
    if (strncmp(v, "false", 5) == 0) { *out = 0u; return 1; }
    return 0;
}

int kont_st_json_get_str(const char *json, const char *key, char *out, size_t cap) {
    if (!out || cap < 2u) return 0;
    const char *v = st_json_find_value(json, key);
    if (!v || *v != '"') return 0;
    const char *q2 = strchr(v + 1, '"');
    if (!q2) return 0;
    size_t len = (size_t)(q2 - (v + 1));
    if (len == 0u || len >= cap) return 0;
    memcpy(out, v + 1, len);
    out[len] = '\0';
    return 1;
}

char *kont_st_read_config_json(const char *model_dir) {
    if (!model_dir || !model_dir[0]) return NULL;
    char path[1024];
    snprintf(path, sizeof(path), "%s/config.json", model_dir);
    FILE *fp = fopen(path, "rb");
    if (!fp) return NULL;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
    long sz = ftell(fp);
    if (sz <= 0 || sz > 2 * 1024 * 1024) { fclose(fp); return NULL; }
    rewind(fp);
    char *buf = (char *)malloc((size_t)sz + 1u);
    if (!buf) { fclose(fp); return NULL; }
    if (fread(buf, 1u, (size_t)sz, fp) != (size_t)sz) { free(buf); fclose(fp); return NULL; }
    fclose(fp);
    buf[sz] = '\0';
    return buf;
}

/* =========================================================================
 * 2. Typed Safetensors Decode, Direct Raw Copy & Canonical 8-Dtype Packing
 * ========================================================================= */

int kont_st_dtype_str_to_kont(const char *s, kont_dtype_t *out) {
    if (strcmp(s, "F32") == 0)     { *out = KONT_DTYPE_F32;      return 1; }
    if (strcmp(s, "F16") == 0)     { *out = KONT_DTYPE_F16;      return 1; }
    if (strcmp(s, "BF16") == 0)    { *out = KONT_DTYPE_BF16;     return 1; }
    if (strcmp(s, "F8_E4M3") == 0) { *out = KONT_DTYPE_FP8_E4M3; return 1; }
    return 0;
}

const char *kont_st_dtype_to_str(kont_dtype_t dt) {
    switch (dt) {
        case KONT_DTYPE_F32:      return "F32";
        case KONT_DTYPE_F16:      return "F16";
        case KONT_DTYPE_BF16:     return "BF16";
        case KONT_DTYPE_FP8_E4M3: return "F8_E4M3";
        default:                  return NULL;
    }
}

float kont_st_fp8_e4m3_to_f32(uint8_t bits) {
    uint32_t sign = ((uint32_t)(bits & 0x80u)) << 24u;
    uint32_t exp  = ((uint32_t)bits >> 3u) & 0xFu;
    uint32_t mant = (uint32_t)bits & 0x7u;
    if (exp == 0u) {
        if (mant == 0u) return 0.0f;
        float v = (float)mant * 0.001953125f;
        return sign ? -v : v;
    }
    if (exp == 15u && mant == 7u) return 0.0f;
    uint32_t fbits = sign | ((exp + 120u) << 23u) | (mant << 20u);
    float f = 0.0f;
    memcpy(&f, &fbits, sizeof(float));
    return f;
}

int kont_st_decode_slice_to_f32(float *dst, size_t count, const uint8_t *src,
                                size_t nbytes, kont_dtype_t src_dt) {
    if (!dst || !src) return 0;
    if (src_dt == KONT_DTYPE_F32) {
        if (!kont_st_validate_tensor_span(0u, nbytes, nbytes, count, 4u)) return 0;
        memcpy(dst, src, nbytes);
        return 1;
    }
    if (src_dt == KONT_DTYPE_F16) {
        if (!kont_st_validate_tensor_span(0u, nbytes, nbytes, count, 2u)) return 0;
        const uint16_t *h = (const uint16_t *)src;
        for (size_t i = 0u; i < count; ++i) dst[i] = kont_f16_to_f32(h[i]);
        return 1;
    }
    if (src_dt == KONT_DTYPE_BF16) {
        if (!kont_st_validate_tensor_span(0u, nbytes, nbytes, count, 2u)) return 0;
        const uint16_t *b = (const uint16_t *)src;
        for (size_t i = 0u; i < count; ++i) dst[i] = kont_bf16_to_f32(b[i]);
        return 1;
    }
    if (src_dt == KONT_DTYPE_FP8_E4M3) {
        if (nbytes != count) return 0;
        for (size_t i = 0u; i < count; ++i) dst[i] = kont_st_fp8_e4m3_to_f32(src[i]);
        return 1;
    }
    return 0;
}

/* Thin C11 ABI entrypoints for cross-language Scheme <-> C11 container bounds verification. */
int32_t kont_container_check_st_header(uint64_t hdr_len, uint64_t file_size) {
    if (file_size > (uint64_t)SIZE_MAX) return 0;
    return kont_st_validate_header_bounds(hdr_len, (size_t)file_size) ? 1 : 0;
}

int32_t kont_container_check_st_shard_name(const char *fname) {
    return kont_st_is_safe_shard_filename(fname) ? 1 : 0;
}

int32_t kont_container_check_gguf_align(uint64_t pos, uint64_t alignment,
                                        uint64_t file_size, uint64_t *out_off) {
    if (pos > (uint64_t)SIZE_MAX || file_size > (uint64_t)SIZE_MAX) return 0;
    size_t res = 0u;
    if (!kont_gguf_align_data_offset((size_t)pos, alignment, (size_t)file_size, &res)) return 0;
    if (out_off) *out_off = (uint64_t)res;
    return 1;
}

int kont_st_quantize_f32_to_split_soa_q4(const float *src, uint32_t rows,
                                         uint32_t cols, uint8_t *dst) {
    if (!src || !dst || (cols & 31u) != 0u) return 0;
    uint32_t nb = cols / 32u;
    size_t qs_off = kont_q4_qs_bytes(rows, cols);
    uint32_t *qs_u32 = (uint32_t *)dst;
    uint16_t *scales = (uint16_t *)(dst + qs_off);
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            const float *x = src + (size_t)r * cols + (size_t)b * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(x[i]);
                if (a > amax) amax = a;
            }
            uint16_t d16 = kont_pack_f16(amax / 7.0f);
            scales[(size_t)r * nb + b] = d16;
            float df = kont_f16_to_f32(d16);
            float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
            uint32_t *out4 = qs_u32 + ((size_t)r * nb + b) * 4u;
            for (uint32_t w = 0u; w < 4u; ++w) {
                uint32_t packed = 0u;
                for (uint32_t j = 0u; j < 8u; ++j) {
                    int v = (int)lrintf(x[w * 8u + j] * inv) + 8;
                    if (v < 0) v = 0;
                    if (v > 15) v = 15;
                    packed |= ((uint32_t)(v & 0xFu)) << (j * 4u);
                }
                out4[w] = packed;
            }
        }
    }
    return 1;
}

int kont_st_pack_f32_into_wt(kont_weight_tensor_t *wt, const float *f32_src,
                             uint32_t rows, uint32_t cols, kont_dtype_t target_dt) {
    size_t nbytes = (target_dt == KONT_DTYPE_Q4_0)
        ? kont_q4_matrix_bytes(rows, cols)
        : kont_dtype_matrix_bytes(target_dt, rows, cols);
    if (nbytes == 0u) return 0;
    uint8_t *buf = kont_alloc_aligned_u8(nbytes);
    if (!buf) return 0;
    int ok = (target_dt == KONT_DTYPE_Q4_0)
        ? kont_st_quantize_f32_to_split_soa_q4(f32_src, rows, cols, buf)
        : kont_quantize_f32_to_dtype(f32_src, rows, cols, target_dt, buf);
    if (!ok) { free(buf); return 0; }
    wt->data = buf; wt->byte_len = nbytes; wt->rows = rows; wt->cols = cols;
    wt->dtype = target_dt; wt->owned = 1u;
    return 1;
}

int kont_st_load_raw_slice_into_wt(kont_weight_tensor_t *wt,
                                   const uint8_t *src, size_t nbytes, kont_dtype_t src_dt,
                                   uint32_t rows, uint32_t cols, kont_dtype_t target_dt) {
    if (src_dt == target_dt) {
        size_t need = kont_dtype_matrix_bytes(target_dt, rows, cols);
        if (need == 0u || nbytes != need) return 0;
        uint8_t *buf = kont_alloc_aligned_u8(need);
        if (!buf) return 0;
        memcpy(buf, src, need);
        wt->data = buf; wt->byte_len = need; wt->rows = rows; wt->cols = cols;
        wt->dtype = target_dt; wt->owned = 1u;
        return 1;
    }
    if (rows == 0u || cols == 0u ||
        (size_t)rows > (SIZE_MAX / sizeof(float)) / (size_t)cols) {
        return 0;
    }
    size_t elems = (size_t)rows * cols;
    float *tmp = (float *)malloc(elems * sizeof(float));
    if (!tmp) return 0;
    int ok = kont_st_decode_slice_to_f32(tmp, elems, src, nbytes, src_dt) &&
             kont_st_pack_f32_into_wt(wt, tmp, rows, cols, target_dt);
    free(tmp);
    return ok;
}

int kont_st_load_matrix_wt(const kont_hf_shards_t *hs, const char *tname,
                           kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols,
                           kont_dtype_t target_dt) {
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    kont_dtype_t src_dt = KONT_DTYPE_F32;
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
        !kont_st_dtype_str_to_kont(dstr, &src_dt) ||
        s1 < s0 || s1 > hs->shards[sh].data_size) {
        return 0;
    }
    return kont_st_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                          rows, cols, target_dt);
}

int kont_st_load_vec_f32(const kont_hf_shards_t *hs, const char *tname,
                         float *dst, uint32_t len) {
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) return 0;
    return kont_load_tensor_f32_from_mmap(dst, len, hs->shards[sh].data_base,
                                          hs->shards[sh].data_size, dstr, s0, s1);
}

/* Load either 3D stacked `mlp.experts.<proj>_proj.weight` OR per-expert
 * `mlp.experts.{e}.<proj>_proj.weight` (`e = 0..E-1`) into `wt` (Lean Thm 138). */
int kont_st_load_moe_expert_wt(const kont_hf_shards_t *hs, uint32_t layer, const char *proj,
                               kont_weight_tensor_t *wt, uint32_t n_experts,
                               uint32_t rows_per_exp, uint32_t cols, kont_dtype_t target_dt) {
    char tname[160];
    snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.%s_proj.weight", layer, proj);
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    if (kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
        kont_dtype_t src_dt = KONT_DTYPE_F32;
        if (!kont_st_dtype_str_to_kont(dstr, &src_dt) || s1 < s0 || s1 > hs->shards[sh].data_size) return 0;
        return kont_st_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                              n_experts * rows_per_exp, cols, target_dt);
    }

    size_t exp_elems = (size_t)rows_per_exp * cols;
    size_t tot_rows  = (size_t)n_experts * rows_per_exp;
    snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.0.%s_proj.weight", layer, proj);
    kont_dtype_t first_dt = KONT_DTYPE_F32;
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
        !kont_st_dtype_str_to_kont(dstr, &first_dt)) {
        return 0;
    }

    if (first_dt == target_dt) {
        size_t exp_bytes = kont_dtype_matrix_bytes(target_dt, rows_per_exp, cols);
        if (exp_bytes == 0u) return 0;
        uint8_t *buf = kont_alloc_aligned_u8((size_t)n_experts * exp_bytes);
        if (!buf) return 0;
        for (uint32_t e = 0u; e < n_experts; ++e) {
            kont_dtype_t edt = KONT_DTYPE_F32;
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.%u.%s_proj.weight", layer, e, proj);
            if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
                !kont_st_dtype_str_to_kont(dstr, &edt) || edt != target_dt ||
                s1 < s0 || s1 > hs->shards[sh].data_size || (s1 - s0) != exp_bytes) {
                free(buf);
                return 0;
            }
            memcpy(buf + (size_t)e * exp_bytes, hs->shards[sh].data_base + s0, exp_bytes);
        }
        wt->data = buf; wt->byte_len = (size_t)n_experts * exp_bytes;
        wt->rows = (uint32_t)tot_rows; wt->cols = cols; wt->dtype = target_dt; wt->owned = 1u;
        return 1;
    }

    float *tmp = (float *)malloc(tot_rows * cols * sizeof(float));
    if (!tmp) return 0;
    int ok = 1;
    for (uint32_t e = 0u; ok && e < n_experts; ++e) {
        kont_dtype_t edt = KONT_DTYPE_F32;
        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.%u.%s_proj.weight", layer, e, proj);
        if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
            !kont_st_dtype_str_to_kont(dstr, &edt) || s1 < s0 || s1 > hs->shards[sh].data_size ||
            !kont_st_decode_slice_to_f32(tmp + (size_t)e * exp_elems, exp_elems,
                                         hs->shards[sh].data_base + s0, s1 - s0, edt)) {
            ok = 0;
        }
    }
    if (ok) ok = kont_st_pack_f32_into_wt(wt, tmp, (uint32_t)tot_rows, cols, target_dt);
    free(tmp);
    return ok;
}

/* =========================================================================
 * 3. Safetensors v1 Binary Directory Serializer (`model.safetensors`)
 * ========================================================================= */

int kont_st_wr_push_vec_f32(kont_st_wr_entry_t *arr, size_t *ne, const char *name,
                            const float *src, uint32_t len) {
    if (!src) return 0;
    kont_st_wr_entry_t *e = &arr[*ne];
    snprintf(e->name, sizeof(e->name), "%s", name);
    snprintf(e->dtype, sizeof(e->dtype), "F32");
    e->rank = 1u; e->shape[0] = len; e->nbytes = (size_t)len * sizeof(float);
    e->buf = (uint8_t *)malloc(e->nbytes);
    if (!e->buf) return 0;
    memcpy(e->buf, src, e->nbytes);
    (*ne)++;
    return 1;
}

int kont_st_wr_push_mat(kont_st_wr_entry_t *arr, size_t *ne, const char *name,
                        const float *src, uint32_t rows, uint32_t cols, kont_dtype_t dt) {
    const char *ds = kont_st_dtype_to_str(dt);
    if (!src || !ds) return 0;
    size_t nb = kont_dtype_matrix_bytes(dt, rows, cols);
    if (nb == 0u) return 0;
    kont_st_wr_entry_t *e = &arr[*ne];
    snprintf(e->name, sizeof(e->name), "%s", name);
    snprintf(e->dtype, sizeof(e->dtype), "%s", ds);
    e->rank = 2u; e->shape[0] = rows; e->shape[1] = cols; e->nbytes = nb;
    e->buf = (uint8_t *)malloc(nb);
    if (!e->buf) return 0;
    if (!kont_quantize_f32_to_dtype(src, rows, cols, dt, e->buf)) {
        free(e->buf); e->buf = NULL; return 0;
    }
    (*ne)++;
    return 1;
}

int kont_st_wr_push_mat3d(kont_st_wr_entry_t *arr, size_t *ne, const char *name,
                          const float *src, uint32_t d0, uint32_t d1, uint32_t d2, kont_dtype_t dt) {
    if (!kont_st_wr_push_mat(arr, ne, name, src, d0 * d1, d2, dt)) return 0;
    kont_st_wr_entry_t *e = &arr[*ne - 1u];
    e->rank = 3u; e->shape[0] = d0; e->shape[1] = d1; e->shape[2] = d2;
    return 1;
}

int kont_st_wr_push_raw(kont_st_wr_entry_t *arr, size_t *ne, const char *name,
                        const char *dtype_str, uint32_t rank, const size_t shape[3],
                        uint8_t *owned_buf, size_t nbytes) {
    if (!arr || !ne || !name || !dtype_str || !owned_buf || rank == 0u || rank > 3u) {
        free(owned_buf);
        return 0;
    }
    kont_st_wr_entry_t *e = &arr[*ne];
    snprintf(e->name, sizeof(e->name), "%s", name);
    snprintf(e->dtype, sizeof(e->dtype), "%s", dtype_str);
    e->rank = rank;
    for (uint32_t i = 0u; i < 3u; ++i) e->shape[i] = (i < rank) ? shape[i] : 0u;
    e->buf = owned_buf;
    e->nbytes = nbytes;
    (*ne)++;
    return 1;
}

int kont_st_wr_flush_and_free(const char *out_dir, kont_st_wr_entry_t *entries, size_t ne, int ok) {
    size_t hdr_cap = ne * 256u + 512u;
    char *hdr = ok ? (char *)malloc(hdr_cap) : NULL;
    if (!hdr) ok = 0;
    size_t pos = 0u;
    if (ok) {
        pos = (size_t)snprintf(hdr, hdr_cap, "{");
        size_t off = 0u;
        for (size_t i = 0u; i < ne; ++i) {
            if (i > 0u) pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, ",");
            if (entries[i].rank == 3u) {
                pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                    "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu,%zu,%zu],\"data_offsets\":[%zu,%zu]}",
                    entries[i].name, entries[i].dtype,
                    entries[i].shape[0], entries[i].shape[1], entries[i].shape[2],
                    off, off + entries[i].nbytes);
            } else if (entries[i].rank == 2u) {
                pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                    "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu,%zu],\"data_offsets\":[%zu,%zu]}",
                    entries[i].name, entries[i].dtype,
                    entries[i].shape[0], entries[i].shape[1],
                    off, off + entries[i].nbytes);
            } else {
                pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                    "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu],\"data_offsets\":[%zu,%zu]}",
                    entries[i].name, entries[i].dtype, entries[i].shape[0],
                    off, off + entries[i].nbytes);
            }
            off += entries[i].nbytes;
        }
        pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, "}");
    }

    char spath[1024];
    snprintf(spath, sizeof(spath), "%s/model.safetensors", out_dir);
    FILE *fp = ok ? fopen(spath, "wb") : NULL;
    if (!fp) ok = 0;
    if (ok) {
        uint64_t hdr_len = (uint64_t)pos;
        ok = (fwrite(&hdr_len, sizeof(uint64_t), 1u, fp) == 1u) &&
             (fwrite(hdr, 1u, pos, fp) == pos);
        for (size_t i = 0u; ok && i < ne; ++i) {
            if (fwrite(entries[i].buf, 1u, entries[i].nbytes, fp) != entries[i].nbytes) ok = 0;
        }
        fclose(fp);
    }

    free(hdr);
    for (size_t i = 0u; i < ne; ++i) free(entries[i].buf);
    free(entries);
    return ok ? 1 : 0;
}
