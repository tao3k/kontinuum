/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Blind Zero-Copy mmap Quantized GGUF v2/v3 Loader (`F32`/`F16`/`BF16`/
 * `Q4_0`/`MXFP4` + Zero-Copy BF16 PLE mmap) & Synthetic Quantized GGUF Emitter.
 */

#if defined(__APPLE__)
#define _DARWIN_C_SOURCE 1
#elif defined(__unix__) || defined(__linux__)
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#ifndef _DEFAULT_SOURCE
#define _DEFAULT_SOURCE 1
#endif
#endif

#include "gguf_internal.h"
#include "kont_container_bounds.h"
#include "kont_qwen4_loader.h"
#include "kont_weight_binding.h"

#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

int kont_prim_resolve_wbt_name(const char *canonical_name, int is_st, uint32_t attempt_k,
                               char *out_name, size_t cap, int *out_role_has_wbt);
kont_model_t *kont_qwen4_wrap_kont_model(kont_qwen4_model_t *qm, kont_dtype_t weight_dtype,
                                         uint32_t tokens_per_block, const char *source_path);

#define PRIM_GGUF_PLE_HOT_CAP (256ULL * 1024ULL * 1024ULL)
#define PRIM_GGUF_ALIGN       32u

/* Shared single-source GGUF uint32 metadata schema (emitter + reader). */
#define PGF(s, f) { s, offsetof(kont_qwen4_config_t, f) }
static const struct { const char *suf; size_t off; } k_prim_gguf_u32_fields[] = {
    PGF("block_count", n_layers), PGF("embedding_length", hidden_dim),
    PGF("hc_count", hc_count), PGF("hc_lowrank", hc_lowrank), PGF("ple_head_dim", ple_head_dim),
    PGF("attention.head_count", n_q_heads), PGF("attention.head_count_kv", n_kv_heads),
    PGF("attention.key_length", head_dim), PGF("rope.dimension_count", rotary_dim),
    PGF("qsa.compress_ratio", qsa_compress_ratio), PGF("qsa.indexer_heads", qsa_idx_heads),
    PGF("qsa.indexer_dim", qsa_idx_dim), PGF("qsa.budget", qsa_budget),
    PGF("qsa.sink", qsa_sink), PGF("qsa.local", qsa_local),
    PGF("ssm.group_count", gdn_n_k_heads), PGF("ssm.head_count", gdn_n_v_heads),
    PGF("ssm.head_k_dim", gdn_head_dim), PGF("ssm.conv_kernel", gdn_conv_kernel),
    PGF("expert_count", n_routed_experts), PGF("expert_used_count", n_experts_per_tok),
    PGF("expert_feed_forward_length", moe_ffn_dim), PGF("expert_shared_feed_forward_length", shared_ffn_dim),
    PGF("vocab_size", vocab_size)
};
#undef PGF

static uint64_t pg_fnv1a(const char *s) {
    uint64_t h = 14695981039346656037ULL;
    for (const unsigned char *p = (const unsigned char *)s; *p; ++p) { h ^= (uint64_t)*p; h *= 1099511628211ULL; }
    return h;
}

/* ---- 1. GGUF v3 Q4_0 Quantization / Dequantization & Binary Writers ---- */

static int pg_quant_ggml_q4_0(const float *src, size_t n_rows, uint32_t cols, uint8_t *dst) {
    if (!src || !dst || (cols & 31u) != 0u) return 0;
    const uint32_t nb = cols / 32u;
    for (size_t r = 0u; r < n_rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            const float *x = src + r * (size_t)cols + (size_t)b * 32u;
            uint8_t *out = dst + (r * (size_t)nb + (size_t)b) * 18u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) { const float a = fabsf(x[i]); if (a > amax) amax = a; }
            const uint16_t d16 = kont_pack_f16(amax / 7.0f); memcpy(out, &d16, 2u);
            const float df = kont_f16_to_f32(d16), inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
            uint8_t q[32];
            for (uint32_t i = 0u; i < 32u; ++i) {
                int v = (int)lrintf(x[i] * inv) + 8;
                q[i] = (uint8_t)(v < 0 ? 0 : (v > 15 ? 15 : v));
            }
            for (uint32_t i = 0u; i < 16u; ++i)
                out[2u + i] = (uint8_t)((q[i] & 0xFu) | ((q[i + 16u] & 0xFu) << 4u));
        }
    }
    return 1;
}

static void pg_dequant_ggml_q4_0(const uint8_t *src, size_t n_blocks, float *dst) {
    for (size_t b = 0u; b < n_blocks; ++b) {
        const uint8_t *blk = src + b * 18u; uint16_t d16 = 0u; memcpy(&d16, blk, 2u);
        const float d = kont_f16_to_f32(d16); float *y = dst + b * 32u;
        for (uint32_t i = 0u; i < 16u; ++i) {
            y[i]       = (float)((int)(blk[2u + i] & 0xFu) - 8) * d;
            y[i + 16u] = (float)((int)(blk[2u + i] >> 4u)  - 8) * d;
        }
    }
}

static int gw_raw(FILE *fp, const void *p, size_t n) { return n == 0u || fwrite(p, 1u, n, fp) == n; }
static int gw_u32(FILE *fp, uint32_t v) { return gw_raw(fp, &v, 4u); }
static int gw_u64(FILE *fp, uint64_t v) { return gw_raw(fp, &v, 8u); }
static int gw_str(FILE *fp, const char *s) { const uint64_t n = (uint64_t)strlen(s); return gw_u64(fp, n) && gw_raw(fp, s, (size_t)n); }
static int gw_kv_raw(FILE *fp, const char *k, uint32_t vt, const void *v, size_t n) { return gw_str(fp, k) && gw_u32(fp, vt) && gw_raw(fp, v, n); }
static int gw_kv_str(FILE *fp, const char *k, const char *v) { return gw_str(fp, k) && gw_u32(fp, GGUF_TYPE_STRING) && gw_str(fp, v); }
static int gw_kv_u32(FILE *fp, const char *k, uint32_t v)    { return gw_kv_raw(fp, k, GGUF_TYPE_UINT32, &v, 4u); }

/* ---- 2. Synthetic Quantized GGUF v3 Emitter ---- */

typedef struct {
    char name[128]; uint32_t n_dims, ggml_type; uint64_t dims[3], offset;
    uint8_t *buf; size_t nbytes;
} prim_gguf_wr_ent_t;
typedef struct { prim_gguf_wr_ent_t *arr; uint32_t n, cap; kont_dtype_t dt; } prim_gguf_wr_vec_t;

static int pg_wr_push(prim_gguf_wr_vec_t *v, const char *name, uint32_t n_dims,
                      const uint64_t dims[3], uint32_t ggml_type, uint8_t *buf, size_t nbytes) {
    if (v->n >= v->cap) {
        const uint32_t nc = v->cap ? (v->cap * 2u) : 128u;
        prim_gguf_wr_ent_t *na = (prim_gguf_wr_ent_t *)realloc(v->arr, (size_t)nc * sizeof(*na));
        if (!na) return 0;
        v->arr = na; v->cap = nc;
    }
    prim_gguf_wr_ent_t *e = &v->arr[v->n++];
    memset(e, 0, sizeof(*e)); snprintf(e->name, sizeof(e->name), "%s", name);
    e->n_dims = n_dims; e->dims[0] = dims[0]; e->dims[1] = dims[1]; e->dims[2] = dims[2];
    e->ggml_type = ggml_type; e->buf = buf; e->nbytes = nbytes;
    return 1;
}

static int32_t pg_collect_cb(void *ctx, const char *name, float *data, uint32_t rank, const uint32_t shape[3]) {
    prim_gguf_wr_vec_t *v = (prim_gguf_wr_vec_t *)ctx;
    if (rank < 1u || rank > 3u) return 0;
    const uint32_t cols = (rank == 1u) ? shape[0] : ((rank == 2u) ? shape[1] : shape[2]);
    const size_t n_rows = (rank == 1u) ? 1u : ((rank == 2u) ? (size_t)shape[0] : (size_t)shape[0] * (size_t)shape[1]);
    const size_t total = n_rows * (size_t)cols;
    const int is_norm = (strstr(name, "norm") != NULL || strstr(name, "_ln") != NULL);
    kont_dtype_t use_dt = KONT_DTYPE_F32;
    if (rank >= 2u && !is_norm) {
        if (v->dt == KONT_DTYPE_F16 || v->dt == KONT_DTYPE_BF16) use_dt = v->dt;
        else if ((v->dt == KONT_DTYPE_Q4_0 || v->dt == KONT_DTYPE_MXFP4) && (cols & 31u) == 0u) use_dt = v->dt;
    }
    uint32_t gtype = GGML_TYPE_F32; size_t nbytes = total * sizeof(float);
    if (use_dt == KONT_DTYPE_F16)        { gtype = GGML_TYPE_F16;   nbytes = total * sizeof(uint16_t); }
    else if (use_dt == KONT_DTYPE_BF16)  { gtype = GGML_TYPE_BF16;  nbytes = total * sizeof(uint16_t); }
    else if (use_dt == KONT_DTYPE_Q4_0)  { gtype = GGML_TYPE_Q4_0;  nbytes = (total / 32u) * 18u; }
    else if (use_dt == KONT_DTYPE_MXFP4) { gtype = GGML_TYPE_MXFP4; nbytes = (total / 32u) * 17u; }
    uint8_t *buf = (uint8_t *)malloc(nbytes ? nbytes : 1u);
    if (!buf) return 0;
    int qok = 1;
    if (use_dt == KONT_DTYPE_F32) memcpy(buf, data, nbytes);
    else if (use_dt == KONT_DTYPE_F16) { uint16_t *o = (uint16_t *)buf; for (size_t i = 0u; i < total; ++i) o[i] = kont_pack_f16(data[i]); }
    else if (use_dt == KONT_DTYPE_BF16) { uint16_t *o = (uint16_t *)buf; for (size_t i = 0u; i < total; ++i) o[i] = kont_pack_bf16(data[i]); }
    else if (use_dt == KONT_DTYPE_Q4_0) qok = pg_quant_ggml_q4_0(data, n_rows, cols, buf);
    else { for (size_t b = 0u; b < total / 32u; ++b) kont_quantize_f32_to_mxfp4_block(data + b * 32u, buf + b * 17u); }
    uint64_t dims[3] = { 0ULL, 0ULL, 0ULL };
    if (rank == 1u) { dims[0] = shape[0]; }
    else if (rank == 2u) { dims[0] = shape[1]; dims[1] = shape[0]; }
    else { dims[0] = shape[2]; dims[1] = shape[1]; dims[2] = shape[0]; }
    if (!qok || !pg_wr_push(v, name, rank, dims, gtype, buf, nbytes)) { free(buf); return 0; }
    return 1;
}

int32_t kont_qwen4_emit_synthetic_gguf(const char *gguf_path, const kont_qwen4_config_t *cfg,
                                       kont_dtype_t weight_dtype, uint64_t seed) {
    if (!gguf_path || !gguf_path[0] || !cfg) return 0;
    if (weight_dtype != KONT_DTYPE_F32 && weight_dtype != KONT_DTYPE_F16 &&
        weight_dtype != KONT_DTYPE_BF16 && weight_dtype != KONT_DTYPE_Q4_0 &&
        weight_dtype != KONT_DTYPE_MXFP4) return 0;
    kont_qwen4_model_t *m = kont_qwen4_model_create_synthetic(cfg, seed);
    if (!m) return 0;

    prim_gguf_wr_vec_t vec = { NULL, 0u, 0u, weight_dtype };
    int ok = kont_qwen4_model_visit_weights(m, pg_collect_cb, &vec);
    if (ok && cfg->ple_layer_id >= 0) {
        const uint16_t *bf16 = NULL; uint64_t rows = 0ULL;
        if (!kont_qwen4_model_ple_backing(m, &bf16, &rows)) ok = 0;
        else {
            const size_t nb = (size_t)rows * (size_t)cfg->ple_head_dim * sizeof(uint16_t);
            uint8_t *pbuf = (uint8_t *)malloc(nb ? nb : 1u);
            char pnm[96]; snprintf(pnm, sizeof(pnm), "layers.%d.ple.table.weight", cfg->ple_layer_id);
            const uint64_t dims[3] = { cfg->ple_head_dim, rows, 0ULL };
            if (!pbuf) ok = 0;
            else {
                memcpy(pbuf, bf16, nb);
                if (!pg_wr_push(&vec, pnm, 2u, dims, GGML_TYPE_BF16, pbuf, nb)) { free(pbuf); ok = 0; }
            }
        }
    }
    char kinds[KONT_QWEN4_MAX_LAYERS + 1u];
    for (uint32_t l = 0u; l < cfg->n_layers; ++l) kinds[l] = cfg->layer_is_qsa[l] ? 'A' : 'S';
    kinds[cfg->n_layers] = '\0';
    uint64_t cur_off = 0ULL;
    for (uint32_t i = 0u; i < vec.n; ++i) {
        vec.arr[i].offset = cur_off;
        cur_off = (cur_off + (uint64_t)vec.arr[i].nbytes + (PRIM_GGUF_ALIGN - 1u)) & ~((uint64_t)PRIM_GGUF_ALIGN - 1u);
    }

    const size_t n_u32 = sizeof(k_prim_gguf_u32_fields) / sizeof(k_prim_gguf_u32_fields[0]);
    FILE *fp = ok ? fopen(gguf_path, "wb") : NULL;
    if (!fp) ok = 0;
    if (ok) {
        ok = gw_u32(fp, KONT_GGUF_MAGIC) && gw_u32(fp, 3u) &&
             gw_u64(fp, (uint64_t)vec.n) && gw_u64(fp, (uint64_t)n_u32 + 9ULL) &&
             gw_kv_str(fp, "general.architecture", "qwen4_moe") &&
             gw_kv_u32(fp, "general.alignment", PRIM_GGUF_ALIGN) &&
             gw_kv_raw(fp, "qwen4_moe.ple_layer_id", GGUF_TYPE_INT32, &cfg->ple_layer_id, 4u) &&
             gw_kv_raw(fp, "qwen4_moe.ple_seed", GGUF_TYPE_UINT64, &cfg->ple_seed, 8u) &&
             gw_kv_raw(fp, "qwen4_moe.eos_token_id", GGUF_TYPE_INT64, &cfg->eos_id, 8u) &&
             gw_kv_raw(fp, "qwen4_moe.attention.layer_norm_rms_epsilon", GGUF_TYPE_FLOAT32, &cfg->rms_eps, 4u) &&
             gw_kv_raw(fp, "qwen4_moe.rope.freq_base", GGUF_TYPE_FLOAT32, &cfg->rope_theta, 4u) &&
             gw_kv_u32(fp, "qwen4_moe.mtp_layers", cfg->has_mtp ? 1u : 0u) &&
             gw_kv_str(fp, "qwen4_moe.ssm.layer_kinds", kinds);
        for (size_t i = 0u; ok && i < n_u32; ++i) {
            char kbuf[96]; uint32_t val = 0u;
            snprintf(kbuf, sizeof(kbuf), "qwen4_moe.%s", k_prim_gguf_u32_fields[i].suf);
            memcpy(&val, (const uint8_t *)cfg + k_prim_gguf_u32_fields[i].off, sizeof(val));
            ok = gw_kv_u32(fp, kbuf, val);
        }
        for (uint32_t i = 0u; ok && i < vec.n; ++i) {
            const prim_gguf_wr_ent_t *e = &vec.arr[i];
            ok = gw_str(fp, e->name) && gw_u32(fp, e->n_dims);
            for (uint32_t d = 0u; ok && d < e->n_dims; ++d) ok = gw_u64(fp, e->dims[d]);
            ok = ok && gw_u32(fp, e->ggml_type) && gw_u64(fp, e->offset);
        }
        static const uint8_t zpad[PRIM_GGUF_ALIGN] = {0};
        if (ok) {
            const long pos = ftell(fp);
            const size_t pad = (pos >= 0) ? (((size_t)PRIM_GGUF_ALIGN - ((size_t)pos & (PRIM_GGUF_ALIGN - 1u))) & (PRIM_GGUF_ALIGN - 1u)) : 0u;
            if (pos < 0 || !gw_raw(fp, zpad, pad)) ok = 0;
        }
        for (uint32_t i = 0u; ok && i < vec.n; ++i) {
            const prim_gguf_wr_ent_t *e = &vec.arr[i];
            const size_t pad = ((size_t)PRIM_GGUF_ALIGN - (e->nbytes & (PRIM_GGUF_ALIGN - 1u))) & (PRIM_GGUF_ALIGN - 1u);
            if (!gw_raw(fp, e->buf, e->nbytes) || !gw_raw(fp, zpad, pad)) ok = 0;
        }
    }
    if (fp && fclose(fp) != 0) ok = 0;
    for (uint32_t i = 0u; i < vec.n; ++i) free(vec.arr[i].buf);
    free(vec.arr); kont_qwen4_model_destroy(m);
    return ok ? 1 : 0;
}

/* ---- 3. Zero-Copy mmap GGUF v2/v3 Reader with Active WBT Lookup ---- */

typedef struct { const uint8_t *base; size_t size, pos; } prim_gguf_cur_t;
typedef struct { int fd; void *mapped; size_t file_size; } prim_gguf_owner_t;
typedef struct { char name[128]; uint32_t n_dims, ggml_type; uint64_t dims[4], offset; } prim_gguf_td_t;
typedef struct {
    const prim_gguf_td_t *ts; uint32_t n_ts, *ht, ht_cap;
    const uint8_t *data_base; size_t data_size;
} prim_gguf_ctx_t;

static void pg_owner_destroy(void *ptr) {
    prim_gguf_owner_t *o = (prim_gguf_owner_t *)ptr;
    if (!o) return;
    if (o->mapped && o->file_size > 0u) (void)munmap(o->mapped, o->file_size);
    if (o->fd >= 0) (void)close(o->fd);
    free(o);
}
static int gr_bytes(prim_gguf_cur_t *c, void *dst, size_t n) {
    if (!c || !kont_gguf_cursor_can_advance(c->pos, c->size, (uint64_t)n)) return 0;
    if (n > 0u) memcpy(dst, c->base + c->pos, n);
    c->pos += n; return 1;
}
static int gr_u32(prim_gguf_cur_t *c, uint32_t *o) { return gr_bytes(c, o, 4u); }
static int gr_u64(prim_gguf_cur_t *c, uint64_t *o) { return gr_bytes(c, o, 8u); }
static int gr_str(prim_gguf_cur_t *c, char *o, size_t cap) {
    uint64_t n = 0ULL;
    if (!gr_u64(c, &n) || !kont_gguf_cursor_can_advance(c->pos, c->size, n)) return 0;
    if (o && cap > 0u) {
        const size_t cp = ((size_t)n < cap - 1u) ? (size_t)n : (cap - 1u);
        if (cp) memcpy(o, c->base + c->pos, cp);
        o[cp] = '\0';
    }
    c->pos += (size_t)n; return 1;
}
static int gr_int(prim_gguf_cur_t *c, uint32_t vt, int64_t *o) {
    if (vt == GGUF_TYPE_UINT32) { uint32_t v; if (!gr_u32(c, &v)) return 0; *o = (int64_t)v; return 1; }
    if (vt == GGUF_TYPE_INT32)  { int32_t  v; if (!gr_bytes(c, &v, 4u)) return 0; *o = (int64_t)v; return 1; }
    if (vt == GGUF_TYPE_UINT64) { uint64_t v; if (!gr_u64(c, &v)) return 0; *o = (int64_t)v; return 1; }
    if (vt == GGUF_TYPE_INT64)  return gr_bytes(c, o, 8u);
    if (vt == GGUF_TYPE_UINT16) { uint16_t v; if (!gr_bytes(c, &v, 2u)) return 0; *o = (int64_t)v; return 1; }
    if (vt == GGUF_TYPE_INT16)  { int16_t  v; if (!gr_bytes(c, &v, 2u)) return 0; *o = (int64_t)v; return 1; }
    if (vt == GGUF_TYPE_UINT8 || vt == GGUF_TYPE_BOOL) { uint8_t v; if (!gr_bytes(c, &v, 1u)) return 0; *o = (int64_t)v; return 1; }
    if (vt == GGUF_TYPE_INT8)   { int8_t   v; if (!gr_bytes(c, &v, 1u)) return 0; *o = (int64_t)v; return 1; }
    return 0;
}
static size_t gr_ssz(uint32_t vt) {
    static const uint8_t tab[13] = { 1, 1, 2, 2, 4, 4, 4, 1, 0, 0, 8, 8, 8 };
    return (vt < 13u) ? (size_t)tab[vt] : 0u;
}
static int gr_skip(prim_gguf_cur_t *c, uint32_t vt, uint32_t depth) {
    if (!c || depth > KONT_GGUF_MAX_ARRAY_DEPTH || c->pos > c->size) return 0;
    if (vt == GGUF_TYPE_STRING) return gr_str(c, NULL, 0u);
    if (vt == GGUF_TYPE_ARRAY) {
        uint32_t et = 0u; uint64_t cnt = 0ULL;
        if (!gr_u32(c, &et) || !gr_u64(c, &cnt)) return 0;
        const size_t ss = gr_ssz(et);
        if (ss > 0u) { if (cnt > (uint64_t)((c->size - c->pos) / ss)) return 0; c->pos += (size_t)cnt * ss; return 1; }
        if (cnt > (uint64_t)(c->size - c->pos)) return 0;
        for (uint64_t i = 0ULL; i < cnt; ++i) if (!gr_skip(c, et, depth + 1u)) return 0;
        return 1;
    }
    const size_t ss = gr_ssz(vt);
    if (!ss || !kont_gguf_cursor_can_advance(c->pos, c->size, (uint64_t)ss)) return 0;
    c->pos += ss; return 1;
}

static const prim_gguf_td_t *pg_find_raw(const prim_gguf_ctx_t *ctx, const char *name) {
    if (!ctx || !ctx->ht || !ctx->ht_cap || !name) return NULL;
    const uint32_t mask = ctx->ht_cap - 1u;
    for (uint32_t p = 0u, pos = (uint32_t)(pg_fnv1a(name) & (uint64_t)mask); p < ctx->ht_cap; ++p, pos = (pos + 1u) & mask) {
        const uint32_t idx = ctx->ht[pos];
        if (idx == UINT32_MAX) return NULL;
        if (strcmp(ctx->ts[idx].name, name) == 0) return &ctx->ts[idx];
    }
    return NULL;
}

static const prim_gguf_td_t *pg_find(const prim_gguf_ctx_t *ctx, const char *name) {
    if (kont_weight_binding_active_generation() > 0u) {
        char wname[160];
        int has_wbt = 0;
        if (kont_prim_resolve_wbt_name(name, 0, 0u, wname, sizeof(wname), &has_wbt)) {
            uint32_t k = 0u;
            do {
                const prim_gguf_td_t *td = pg_find_raw(ctx, wname);
                if (td) return td;
            } while (kont_prim_resolve_wbt_name(name, 0, ++k, wname, sizeof(wname), NULL));
            return NULL;
        }
        if (has_wbt) return NULL;
    }
    return pg_find_raw(ctx, name);
}

static int32_t pg_fill_weight(void *vctx, const char *name, float *dst, uint32_t rank, const uint32_t shape[3]) {
    const prim_gguf_ctx_t *ctx = (const prim_gguf_ctx_t *)vctx;
    const prim_gguf_td_t *td = pg_find(ctx, name);
    if (!td || td->n_dims != rank) return 0;
    if (rank == 1u) { if (td->dims[0] != shape[0]) return 0; }
    else if (rank == 2u) { if (td->dims[0] != shape[1] || td->dims[1] != shape[0]) return 0; }
    else if (rank == 3u) { if (td->dims[0] != shape[2] || td->dims[1] != shape[1] || td->dims[2] != shape[0]) return 0; }
    else return 0;

    uint64_t cnt64 = 1ULL, need64 = 0ULL;
    for (uint32_t i = 0u; i < rank; ++i) if (!kont_mul_u64_checked(cnt64, shape[i], &cnt64)) return 0;
    if (cnt64 == 0ULL || cnt64 > (uint64_t)SIZE_MAX) return 0;
    const size_t cnt = (size_t)cnt64;
    const uint64_t cols = td->dims[0];
    if (td->ggml_type == GGML_TYPE_F32) { if (!kont_mul_u64_checked(cnt64, 4ULL, &need64)) return 0; }
    else if (td->ggml_type == GGML_TYPE_F16 || td->ggml_type == GGML_TYPE_BF16) { if (!kont_mul_u64_checked(cnt64, 2ULL, &need64)) return 0; }
    else if (td->ggml_type == GGML_TYPE_Q4_0) { if ((cols & 31ULL) != 0ULL || !kont_mul_u64_checked(cnt64 / 32ULL, 18ULL, &need64)) return 0; }
    else if (td->ggml_type == GGML_TYPE_MXFP4) { if ((cols & 31ULL) != 0ULL || !kont_mul_u64_checked(cnt64 / 32ULL, 17ULL, &need64)) return 0; }
    else return 0;
    if (td->offset > (uint64_t)ctx->data_size || need64 > (uint64_t)ctx->data_size - td->offset) return 0;

    const uint8_t *src = ctx->data_base + (size_t)td->offset;
    if (td->ggml_type == GGML_TYPE_F32) memcpy(dst, src, (size_t)need64);
    else if (td->ggml_type == GGML_TYPE_F16) { for (size_t i = 0u; i < cnt; ++i) { uint16_t b; memcpy(&b, src + 2u * i, 2u); dst[i] = kont_f16_to_f32(b); } }
    else if (td->ggml_type == GGML_TYPE_BF16) { for (size_t i = 0u; i < cnt; ++i) { uint16_t b; memcpy(&b, src + 2u * i, 2u); dst[i] = kont_bf16_to_f32(b); } }
    else if (td->ggml_type == GGML_TYPE_Q4_0) pg_dequant_ggml_q4_0(src, cnt / 32u, dst);
    else kont_dequant_mxfp4_row(src, dst, cnt);
    return 1;
}

static int32_t pg_qfill_weight(void *vctx, const char *name, uint32_t rows, uint32_t cols,
                               kont_qwen4_quant_mat_t *out_qmat) {
    const prim_gguf_ctx_t *ctx = (const prim_gguf_ctx_t *)vctx;
    const prim_gguf_td_t *td = pg_find(ctx, name);
    if (!td || !out_qmat || rows == 0u || cols == 0u) return -1;
    if (td->n_dims == 2u) {
        if (td->dims[0] != (uint64_t)cols || td->dims[1] != (uint64_t)rows) return -1;
    } else if (td->n_dims == 3u) {
        uint64_t r64 = 0ULL;
        if (td->dims[0] != (uint64_t)cols || !kont_mul_u64_checked(td->dims[1], td->dims[2], &r64) || r64 != (uint64_t)rows) return -1;
    } else return -1;
    uint64_t cnt64 = 0ULL, need64 = 0ULL;
    if (!kont_mul_u64_checked((uint64_t)rows, (uint64_t)cols, &cnt64) || cnt64 == 0ULL || cnt64 > (uint64_t)SIZE_MAX) return -1;
    kont_dtype_t kdt = KONT_DTYPE_F32; size_t align = 1u;
    if (td->ggml_type == GGML_TYPE_Q4_0) { if ((cols & 31u) != 0u || !kont_mul_u64_checked(cnt64 / 32ULL, 18ULL, &need64)) return -1; kdt = KONT_DTYPE_Q4_0; }
    else if (td->ggml_type == GGML_TYPE_MXFP4) { if ((cols & 31u) != 0u || !kont_mul_u64_checked(cnt64 / 32ULL, 17ULL, &need64)) return -1; kdt = KONT_DTYPE_MXFP4; }
    else if (td->ggml_type == GGML_TYPE_F16 || td->ggml_type == GGML_TYPE_BF16) {
        if (!kont_mul_u64_checked(cnt64, 2ULL, &need64)) return -1;
        kdt = (td->ggml_type == GGML_TYPE_F16) ? KONT_DTYPE_F16 : KONT_DTYPE_BF16; align = 2u;
    } else if (td->ggml_type == GGML_TYPE_F32) {
        if (!kont_mul_u64_checked(cnt64, 4ULL, &need64)) return -1;
        kdt = KONT_DTYPE_F32; align = 4u;
    } else return -1;
    if (td->offset > (uint64_t)ctx->data_size || need64 > (uint64_t)ctx->data_size - td->offset) return -1;
    const uint8_t *src = ctx->data_base + (size_t)td->offset;
    if (align > 1u && (((uintptr_t)src) & (align - 1u)) != 0u) return 0;
    out_qmat->data = src; out_qmat->byte_len = (size_t)need64;
    out_qmat->rows = rows; out_qmat->cols = cols;
    out_qmat->dtype = (uint32_t)kdt; out_qmat->owned = 0u;
    return 1;
}

kont_model_t *kont_gguf_load_qwen4_moe(const char *path, const kont_model_load_opts_t *opts) {
    if (!path || !opts || opts->tokens_per_block == 0u) return NULL;
    const int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 32) { close(fd); return NULL; }
    const size_t fsz = (size_t)st.st_size;
    void *mp = mmap(NULL, fsz, PROT_READ, MAP_PRIVATE, fd, 0);
    prim_gguf_owner_t *own = (mp != MAP_FAILED) ? (prim_gguf_owner_t *)calloc(1u, sizeof(*own)) : NULL;
    if (!own) { if (mp != MAP_FAILED) munmap(mp, fsz); close(fd); return NULL; }
    own->fd = fd; own->mapped = mp; own->file_size = fsz;

    prim_gguf_td_t *ts = NULL; uint32_t *ht = NULL;
    prim_gguf_cur_t cur = { (const uint8_t *)mp, fsz, 0u };
    uint32_t magic = 0u, ver = 0u, alignment = PRIM_GGUF_ALIGN;
    uint64_t tcnt = 0ULL, kvcnt = 0ULL;
    if (!gr_u32(&cur, &magic) || magic != KONT_GGUF_MAGIC || !gr_u32(&cur, &ver) || (ver != 2u && ver != 3u) ||
        !gr_u64(&cur, &tcnt) || !gr_u64(&cur, &kvcnt) ||
        !tcnt || tcnt > KONT_GGUF_MAX_TENSOR_COUNT || kvcnt > KONT_GGUF_MAX_KV_COUNT) goto fail;

    kont_qwen4_config_t cfg; memset(&cfg, 0, sizeof(cfg));
    cfg.hc_count = KONT_QWEN4_HC_COUNT; cfg.ple_layer_id = -1;
    cfg.ple_head_dim = KONT_QWEN4_PLE_HEAD_DIM; cfg.ple_seed = KONT_QWEN4_PLE_DEFAULT_SEED;
    cfg.qsa_compress_ratio = KONT_QWEN4_QSA_COMPRESS_RATIO;
    cfg.qsa_idx_heads = KONT_QWEN4_QSA_INDEXER_HEADS; cfg.qsa_idx_dim = KONT_QWEN4_QSA_INDEXER_HEAD_DIM;
    cfg.qsa_budget = KONT_QWEN4_QSA_DEFAULT_BUDGET * KONT_QWEN4_QSA_COMPRESS_RATIO;
    cfg.gdn_conv_kernel = 4u; cfg.eos_id = KONT_QWEN4_PLE_DEFAULT_EOS; cfg.rms_eps = 1e-6f; cfg.rope_theta = 1e7f;

    char arch[32] = "", kinds[KONT_QWEN4_MAX_LAYERS + 4u] = "", key[160];
    const size_t n_u32 = sizeof(k_prim_gguf_u32_fields) / sizeof(k_prim_gguf_u32_fields[0]);
    for (uint64_t i = 0ULL; i < kvcnt; ++i) {
        uint32_t vt = 0u; int64_t iv = 0;
        if (!gr_str(&cur, key, sizeof(key)) || !gr_u32(&cur, &vt)) goto fail;
        if (strcmp(key, "general.architecture") == 0 && vt == GGUF_TYPE_STRING) { if (!gr_str(&cur, arch, sizeof(arch))) goto fail; continue; }
        if (strcmp(key, "general.alignment") == 0) {
            if (!gr_int(&cur, vt, &iv) || iv < 1 || iv > 4096 || ((uint64_t)iv & ((uint64_t)iv - 1ULL)) != 0ULL) goto fail;
            alignment = (uint32_t)iv; continue;
        }
        const char *dot = strchr(key, '.');
        if (dot) {
            const char *s = dot + 1;
            if (strcmp(s, "ssm.layer_kinds") == 0 && vt == GGUF_TYPE_STRING) { if (!gr_str(&cur, kinds, sizeof(kinds))) goto fail; continue; }
            if (strcmp(s, "attention.layer_norm_rms_epsilon") == 0 && vt == GGUF_TYPE_FLOAT32) { if (!gr_bytes(&cur, &cfg.rms_eps, 4u)) goto fail; continue; }
            if (strcmp(s, "rope.freq_base") == 0 && vt == GGUF_TYPE_FLOAT32) { if (!gr_bytes(&cur, &cfg.rope_theta, 4u)) goto fail; continue; }
            if (strcmp(s, "ple_layer_id") == 0) { if (!gr_int(&cur, vt, &iv)) goto fail; cfg.ple_layer_id = (int32_t)iv; continue; }
            if (strcmp(s, "eos_token_id") == 0) { if (!gr_int(&cur, vt, &iv)) goto fail; cfg.eos_id = iv; continue; }
            if (strcmp(s, "ple_seed") == 0)     { if (!gr_int(&cur, vt, &iv) || iv < 0) goto fail; cfg.ple_seed = (uint64_t)iv; continue; }
            if (strcmp(s, "mtp_layers") == 0)   { if (!gr_int(&cur, vt, &iv) || iv < 0) goto fail; cfg.has_mtp = iv > 0; continue; }
            int matched = 0;
            for (size_t u = 0u; u < n_u32; ++u) {
                if (strcmp(s, k_prim_gguf_u32_fields[u].suf) == 0) {
                    if (!gr_int(&cur, vt, &iv) || iv < 0 || iv > (int64_t)UINT32_MAX) goto fail;
                    const uint32_t v32 = (uint32_t)iv;
                    memcpy((uint8_t *)&cfg + k_prim_gguf_u32_fields[u].off, &v32, sizeof(v32));
                    matched = 1; break;
                }
            }
            if (matched) continue;
        }
        if (!gr_skip(&cur, vt, 0u)) goto fail;
    }
    if ((strcmp(arch, "qwen4_moe") != 0 && strcmp(arch, "qwen4moe") != 0) ||
        cfg.n_layers == 0u || cfg.n_layers > KONT_QWEN4_MAX_LAYERS) goto fail;
    if (kinds[0]) {
        if (strlen(kinds) != (size_t)cfg.n_layers) goto fail;
        for (uint32_t l = 0u; l < cfg.n_layers; ++l) {
            if (kinds[l] == 'A' || kinds[l] == 'a') cfg.layer_is_qsa[l] = 1u;
            else if (kinds[l] == 'S' || kinds[l] == 's') cfg.layer_is_qsa[l] = 0u;
            else goto fail;
        }
    } else for (uint32_t l = 0u; l < cfg.n_layers; ++l) cfg.layer_is_qsa[l] = (((l + 1u) % 4u) == 0u) ? 1u : 0u;

    if (!(ts = (prim_gguf_td_t *)calloc((size_t)tcnt, sizeof(*ts)))) goto fail;
    for (uint64_t i = 0ULL; i < tcnt; ++i) {
        if (!gr_str(&cur, ts[i].name, sizeof(ts[i].name)) ||
            !gr_u32(&cur, &ts[i].n_dims) || ts[i].n_dims == 0u || ts[i].n_dims > 4u) goto fail;
        for (uint32_t d = 0u; d < ts[i].n_dims; ++d) if (!gr_u64(&cur, &ts[i].dims[d])) goto fail;
        if (!gr_u32(&cur, &ts[i].ggml_type) || !gr_u64(&cur, &ts[i].offset)) goto fail;
    }
    size_t data_off = 0u;
    if (!kont_gguf_align_data_offset(cur.pos, (uint64_t)alignment, fsz, &data_off)) goto fail;

    uint32_t hcap = 64u;
    while ((uint64_t)hcap < tcnt * 2ULL) { if (hcap > (UINT32_MAX >> 1)) goto fail; hcap <<= 1; }
    if (!(ht = (uint32_t *)malloc((size_t)hcap * sizeof(uint32_t)))) goto fail;
    for (uint32_t i = 0u; i < hcap; ++i) ht[i] = UINT32_MAX;
    for (uint32_t i = 0u; i < (uint32_t)tcnt; ++i) {
        uint32_t pos = (uint32_t)(pg_fnv1a(ts[i].name) & (uint64_t)(hcap - 1u));
        while (ht[pos] != UINT32_MAX) { if (strcmp(ts[ht[pos]].name, ts[i].name) == 0) goto fail; pos = (pos + 1u) & (hcap - 1u); }
        ht[pos] = i;
    }

    prim_gguf_ctx_t gctx = { ts, (uint32_t)tcnt, ht, hcap, (const uint8_t *)mp + data_off, fsz - data_off };
    kont_dtype_t primary_dt = KONT_DTYPE_F32;
    const prim_gguf_td_t *td_emb = pg_find(&gctx, "model.embed_tokens.weight");
    if (td_emb) (void)ggml_type_to_kont_dtype(td_emb->ggml_type, &primary_dt);

    const void *ple_base = NULL; uint64_t ple_bytes = 0ULL, ple_rows = 0ULL;
    if (cfg.ple_layer_id >= 0) {
        char pn1[96], pn2[96];
        snprintf(pn1, sizeof(pn1), "layers.%d.ple.table.weight", cfg.ple_layer_id);
        snprintf(pn2, sizeof(pn2), "model.layers.%d.ple.table.weight", cfg.ple_layer_id);
        const prim_gguf_td_t *pt = pg_find(&gctx, pn1);
        if (!pt) pt = pg_find(&gctx, pn2);
        uint64_t elems = 0ULL, bytes = 0ULL;
        if (!pt || pt->ggml_type != GGML_TYPE_BF16 || pt->n_dims != 2u ||
            pt->dims[0] != (uint64_t)cfg.ple_head_dim || pt->dims[1] == 0ULL ||
            !kont_mul_u64_checked(pt->dims[0], pt->dims[1], &elems) ||
            !kont_mul_u64_checked(elems, 2ULL, &bytes) ||
            pt->offset > (uint64_t)gctx.data_size || bytes > (uint64_t)gctx.data_size - pt->offset) goto fail;
        ple_base = gctx.data_base + (size_t)pt->offset; ple_bytes = bytes; ple_rows = pt->dims[1];
    }

    kont_qwen4_model_t *qm = kont_qwen4_model_create_from_loader_ex(
        &cfg, pg_fill_weight, pg_qfill_weight, &gctx, ple_base, ple_bytes, ple_rows, PRIM_GGUF_PLE_HOT_CAP,
        own->fd, own, pg_owner_destroy);
    free(ht); free(ts);
    if (!qm) { pg_owner_destroy(own); return NULL; }
    kont_qwen4_model_set_mmap_backing(qm, mp, fsz);
    kont_model_t *m = kont_qwen4_wrap_kont_model(qm, primary_dt, opts->tokens_per_block, path);
    if (!m) { kont_qwen4_model_destroy(qm); return NULL; }
    return m;
fail:
    free(ht); free(ts); pg_owner_destroy(own); return NULL;
}
