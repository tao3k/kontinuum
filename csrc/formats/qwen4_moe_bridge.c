/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3D Track 1: Main Engine Bridge for `Qwen/Qwen4-35B-A3B`
 * (`qwen4_moe`) wiring Safetensors & Quantized GGUF (`F32`/`F16`/`BF16`/
 * `Q4_0`/`MXFP4` + Zero-Copy BF16 PLE mmap) into `kont_model_load()` and
 * `kont_model_has_mtp_head()` / `kont_model_mtp_propose_tokens()`.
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
#include "kont_abi_spec_frontier.h"
#include "kont_container_bounds.h"
#include "kont_qwen4_loader.h"
#include "kont_weight_binding.h"

#include <ctype.h>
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

#define Q4B_MAX_CFG_BYTES (16u * 1024u * 1024u)
#define Q4B_PLE_HOT_CAP   (256ULL * 1024ULL * 1024ULL)
#define Q4B_GGUF_ALIGN    32u

/* Shared single-source GGUF `qwen4_moe.*` uint32 metadata schema (emitter + reader). */
#define Q4F(s, f) { s, offsetof(kont_qwen4_config_t, f) }
static const struct { const char *suf; size_t off; } k_q4g_u32_fields[] = {
    Q4F("block_count", n_layers), Q4F("embedding_length", hidden_dim),
    Q4F("hc_count", hc_count), Q4F("hc_lowrank", hc_lowrank), Q4F("ple_head_dim", ple_head_dim),
    Q4F("attention.head_count", n_q_heads), Q4F("attention.head_count_kv", n_kv_heads),
    Q4F("attention.key_length", head_dim), Q4F("rope.dimension_count", rotary_dim),
    Q4F("qsa.compress_ratio", qsa_compress_ratio), Q4F("qsa.indexer_heads", qsa_idx_heads),
    Q4F("qsa.indexer_dim", qsa_idx_dim), Q4F("qsa.budget", qsa_budget),
    Q4F("qsa.sink", qsa_sink), Q4F("qsa.local", qsa_local),
    Q4F("ssm.group_count", gdn_n_k_heads), Q4F("ssm.head_count", gdn_n_v_heads),
    Q4F("ssm.head_k_dim", gdn_head_dim), Q4F("ssm.conv_kernel", gdn_conv_kernel),
    Q4F("expert_count", n_routed_experts), Q4F("expert_used_count", n_experts_per_tok),
    Q4F("expert_feed_forward_length", moe_ffn_dim), Q4F("expert_shared_feed_forward_length", shared_ffn_dim),
    Q4F("vocab_size", vocab_size)
};
#undef Q4F

/* ---- 1. Portable Helpers: Path, Bounded JSON Probe, Hashing ---- */

static int q4b_join(char *out, size_t cap, const char *dir, const char *file) {
    if (!out || !dir || !file || !dir[0] || !file[0]) return 0;
    const size_t dl = strlen(dir);
    const int n = snprintf(out, cap, (dir[dl - 1u] == '/') ? "%s%s" : "%s/%s", dir, file);
    return (n > 0 && (size_t)n < cap) ? 1 : 0;
}
static uint64_t q4b_fnv1a(const char *s) {
    uint64_t h = 14695981039346656037ULL;
    for (const unsigned char *p = (const unsigned char *)s; *p; ++p) { h ^= (uint64_t)*p; h *= 1099511628211ULL; }
    return h;
}
static const char *q4j_ws(const char *p, const char *e) { while (p < e && isspace((unsigned char)*p)) ++p; return p; }
static const char *q4j_str(const char *p, const char *e) {
    if (p >= e || *p != '"') return NULL;
    for (++p; p < e; ++p) { if (*p == '\\') { if (++p >= e) return NULL; } else if (*p == '"') return p + 1; }
    return NULL;
}
static const char *q4j_skip(const char *p, const char *e) {
    p = q4j_ws(p, e); if (p >= e) return NULL;
    if (*p == '"') return q4j_str(p, e);
    if (*p == '{' || *p == '[') {
        const char o = *p, cl = (*p == '{') ? '}' : ']';
        for (int d = 0; p < e; ++p) {
            if (*p == '"') { if (!(p = q4j_str(p, e))) return NULL; --p; }
            else if (*p == o) ++d; else if (*p == cl && --d == 0) return p + 1;
        }
        return NULL;
    }
    const char *s = p;
    while (p < e && *p != ',' && *p != '}' && *p != ']' && !isspace((unsigned char)*p)) ++p;
    return (p > s) ? p : NULL;
}

int32_t kont_hf_dir_is_qwen4_moe(const char *path) {
    if (!path || !path[0]) return 0;
    char cfg_path[1024];
    if (!q4b_join(cfg_path, sizeof(cfg_path), path, "config.json")) return 0;
    const int fd = open(cfg_path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 ||
        (uint64_t)st.st_size > (uint64_t)Q4B_MAX_CFG_BYTES) { close(fd); return 0; }
    const size_t sz = (size_t)st.st_size;
    char *buf = (char *)malloc(sz + 1u);
    if (!buf) { close(fd); return 0; }
    for (size_t got = 0u; got < sz;) {
        const ssize_t r = read(fd, buf + got, sz - got);
        if (r < 0) { if (errno == EINTR) continue; free(buf); close(fd); return 0; }
        if (r == 0) { free(buf); close(fd); return 0; }
        got += (size_t)r;
    }
    close(fd); buf[sz] = '\0';
    int32_t match = 0;
    const char *e = buf + sz, *p = q4j_ws(buf, e);
    if (p < e && *p == '{') {
        for (p = q4j_ws(p + 1, e); p < e && *p != '}'; p = q4j_ws(p, e)) {
            const char *ks = p + 1, *ke = q4j_str(p, e); if (!ke) break;
            p = q4j_ws(ke, e); if (p >= e || *p != ':') break;
            const char *v0 = q4j_ws(p + 1, e), *v1 = q4j_skip(v0, e); if (!v1) break;
            if ((size_t)(ke - 1 - ks) == 10u && memcmp(ks, "model_type", 10u) == 0) {
                match = ((size_t)(v1 - v0) == 11u && v0[0] == '"' && v1[-1] == '"' && !memcmp(v0 + 1, "qwen4_moe", 9u));
                break;
            }
            p = q4j_ws(v1, e); if (p < e && *p == ',') ++p;
        }
    }
    free(buf); return match;
}

/* ---- 2. Main Engine Wrapper & Native MTP + Lane-B PLE Wave Prefetch ---- */

kont_qwen4_model_t *kont_model_qwen4_handle(const kont_model_t *model) { return model ? model->qwen4_model : NULL; }

static kont_model_t *kont_qwen4_wrap_kont_model(kont_qwen4_model_t *qm, kont_dtype_t weight_dtype,
                                                uint32_t tokens_per_block, const char *source_path) {
    if (!qm || tokens_per_block == 0u) return NULL;
    const kont_qwen4_config_t *cfg = kont_qwen4_model_config(qm);
    if (!cfg || !cfg->n_layers || !cfg->hidden_dim || !cfg->vocab_size) return NULL;
    const uint32_t ffn = cfg->moe_ffn_dim ? cfg->moe_ffn_dim : cfg->shared_ffn_dim;
    kont_model_t *m = kont_alloc_empty_model_ex(cfg->n_layers, cfg->hidden_dim, cfg->n_q_heads,
                                                cfg->n_kv_heads, cfg->head_dim, ffn, cfg->vocab_size, tokens_per_block);
    if (!m) return NULL;
    m->weight_dtype = (uint32_t)((weight_dtype < KONT_DTYPE_COUNT) ? weight_dtype : KONT_DTYPE_F32);
    m->state_kind = (uint32_t)KONT_STATE_SSM_SNAPSHOT; m->ssm_decoupled_pool = 1u;
    m->ssm_n_heads = cfg->gdn_n_v_heads; m->ssm_n_k_heads = cfg->gdn_n_k_heads;
    m->ssm_head_k_dim = cfg->gdn_head_dim; m->ssm_head_v_dim = cfg->gdn_head_dim;
    m->ssm_conv_kernel = cfg->gdn_conv_kernel; m->ssm_q_scale_inv_sqrt = 1u;
    m->has_attn_q_gate = 1u; m->has_qk_norm = 1u;
    m->n_routed_experts = cfg->n_routed_experts; m->n_experts_per_tok = cfg->n_experts_per_tok;
    m->moe_ffn_dim = cfg->moe_ffn_dim; m->shared_ffn_dim = cfg->shared_ffn_dim; m->moe_norm_topk_prob = 1u;
    m->rms_eps = cfg->rms_eps; m->rope_theta = cfg->rope_theta; m->rope_dim = cfg->rotary_dim; m->rope_neox = 1u;
    snprintf(m->arch_name, sizeof(m->arch_name), "qwen4_moe");
    snprintf(m->model_name, sizeof(m->model_name), "qwen4_moe-%uL-%ud", cfg->n_layers, cfg->hidden_dim);
    if (source_path && source_path[0]) {
        const size_t plen = strlen(source_path) + 1u;
        if (!(m->source_path = (char *)malloc(plen))) { kont_model_destroy(m); return NULL; }
        memcpy(m->source_path, source_path, plen);
    }
    if (!(m->layer_kinds = (uint8_t *)calloc(cfg->n_layers, sizeof(uint8_t)))) { kont_model_destroy(m); return NULL; }
    uint32_t n_ssm = 0u, n_attn = 0u;
    for (uint32_t l = 0u; l < cfg->n_layers; ++l) {
        m->layer_kinds[l] = cfg->layer_is_qsa[l] ? (uint8_t)KONT_LAYER_ATTN_GQA : (uint8_t)KONT_LAYER_DELTANET_SSM;
        if (cfg->layer_is_qsa[l]) n_attn++; else n_ssm++;
    }
    m->ssm_n_layers = n_ssm; m->attn_n_layers = n_attn;
    if (n_ssm > 0u) { if (!kont_hybrid_ssm_recompute_slab_layout(m)) { kont_model_destroy(m); return NULL; } }
    else { m->state_kind = (uint32_t)KONT_STATE_PAGED_KV; m->ssm_decoupled_pool = 0u; }
    m->qwen4_model = qm;
    return m;
}

kont_model_t *kont_load_hf_dir_qwen4_moe(const char *path, kont_dtype_t target_dtype, uint32_t tokens_per_block) {
    if (!path || !path[0] || tokens_per_block == 0u) return NULL;
    kont_qwen4_model_t *qm = kont_qwen4_model_load_safetensors_dir(path, Q4B_PLE_HOT_CAP);
    if (!qm) return NULL;
    kont_model_t *m = kont_qwen4_wrap_kont_model(qm, (target_dtype < KONT_DTYPE_COUNT) ? target_dtype : KONT_DTYPE_F32,
                                                 tokens_per_block, path);
    if (!m) { kont_qwen4_model_destroy(qm); return NULL; }
    return m;
}

int32_t kont_qwen4_mtp_propose_f32(kont_qwen4_model_t *model, const float *last_hidden_H, int32_t root_tok,
                                   int64_t prev_tok1, int64_t prev_tok2, uint32_t max_steps,
                                   int32_t *out_tokens, uint32_t *out_ple_prefetches) {
    if (out_ple_prefetches) *out_ple_prefetches = 0u;
    if (!model || !out_tokens || max_steps == 0u) return 0;
    const kont_qwen4_config_t *cfg = kont_qwen4_model_config(model);
    if (!cfg || !cfg->has_mtp || root_tok < 0 || (uint32_t)root_tok >= cfg->vocab_size) return 0;
    float *fallback_hid = NULL; const float *hid_ptr = last_hidden_H;
    if (!hid_ptr) {
        if (!(fallback_hid = (float *)calloc(cfg->hidden_dim, sizeof(float)))) return 0;
        (void)kont_qwen4_model_embed_row_f32(model, root_tok, fallback_hid);
        hid_ptr = fallback_hid;
    }
    kont_qwen4_session_t *tmp_sess = kont_qwen4_session_create(model, 1u);
    if (!tmp_sess) { free(fallback_hid); return 0; }
    uint32_t pref = 0u;
    const int32_t n = kont_qwen4_mtp_draft_resident_or_cpu(model, tmp_sess, hid_ptr, root_tok, max_steps, out_tokens, &pref);
    kont_qwen4_session_destroy(tmp_sess); free(fallback_hid);
    if (n <= 0) return 0;
    kont_qwen4_ple_strata_t *ps = kont_qwen4_model_ple_strata(model);
    if (ps && cfg->ple_layer_id >= 0) {
        kont_qwen4_ple_params_t pp; kont_qwen4_ple_stats_t pst;
        kont_qwen4_ple_strata_get_stats(ps, &pst);
        if (pst.n_rows > 0ULL && kont_qwen4_ple_init_params(&pp, cfg->ple_seed, cfg->vocab_size, 0u)) {
            const uint32_t total_toks = (uint32_t)n + 1u, n_wave = total_toks * KONT_QWEN4_PLE_TOTAL_HEADS;
            uint64_t *wrows = (uint64_t *)malloc((size_t)n_wave * sizeof(uint64_t));
            if (wrows) {
                int64_t p1 = prev_tok1, p2 = prev_tok2;
                for (uint32_t i = 0u; i < total_toks; ++i) {
                    const int64_t cur = (i == 0u) ? (int64_t)root_tok : (int64_t)out_tokens[i - 1u];
                    uint64_t *dst = wrows + (size_t)i * KONT_QWEN4_PLE_TOTAL_HEADS;
                    if (kont_qwen4_ple_hash_token(&pp, cur, p1, p2, cfg->eos_id, dst) && pst.n_rows < pp.total_rows)
                        for (uint32_t h = 0u; h < KONT_QWEN4_PLE_TOTAL_HEADS; ++h) dst[h] %= pst.n_rows;
                    p2 = p1; p1 = cur;
                }
                pref += kont_qwen4_ple_strata_prefetch_wave(ps, wrows, n_wave, KONT_QWEN4_PLE_MAX_PREFETCH_Q_CAP, NULL);
                free(wrows);
            }
        }
    }
    if (out_ple_prefetches) *out_ple_prefetches = pref;
    return n;
}

/* ---- 3. GGUF v3 Q4_0 Quantization / Dequantization & Binary Writers ---- */

static int q4b_quant_ggml_q4_0(const float *src, size_t n_rows, uint32_t cols, uint8_t *dst) {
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
            for (uint32_t i = 0u; i < 32u; ++i) { int v = (int)lrintf(x[i] * inv) + 8; q[i] = (uint8_t)(v < 0 ? 0 : (v > 15 ? 15 : v)); }
            for (uint32_t i = 0u; i < 16u; ++i) out[2u + i] = (uint8_t)((q[i] & 0xFu) | ((q[i + 16u] & 0xFu) << 4u));
        }
    }
    return 1;
}
static void q4b_dequant_ggml_q4_0(const uint8_t *src, size_t n_blocks, float *dst) {
    for (size_t b = 0u; b < n_blocks; ++b) {
        const uint8_t *blk = src + b * 18u; uint16_t d16 = 0u; memcpy(&d16, blk, 2u);
        const float d = kont_f16_to_f32(d16); float *y = dst + b * 32u;
        for (uint32_t i = 0u; i < 16u; ++i) {
            y[i] = (float)((int)(blk[2u + i] & 0xFu) - 8) * d;
            y[i + 16u] = (float)((int)(blk[2u + i] >> 4u) - 8) * d;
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

/* ---- 4. Synthetic `qwen4_moe` GGUF v3 Emitter ---- */

typedef struct { char name[128]; uint32_t n_dims, ggml_type; uint64_t dims[3], offset; uint8_t *buf; size_t nbytes; } q4g_wr_ent_t;
typedef struct { q4g_wr_ent_t *arr; uint32_t n, cap; kont_dtype_t dt; } q4g_wr_vec_t;

static int q4g_wr_push(q4g_wr_vec_t *v, const char *name, uint32_t n_dims,
                       const uint64_t dims[3], uint32_t ggml_type, uint8_t *buf, size_t nbytes) {
    if (v->n >= v->cap) {
        const uint32_t nc = v->cap ? (v->cap * 2u) : 128u;
        q4g_wr_ent_t *na = (q4g_wr_ent_t *)realloc(v->arr, (size_t)nc * sizeof(*na));
        if (!na) return 0;
        v->arr = na; v->cap = nc;
    }
    q4g_wr_ent_t *e = &v->arr[v->n++];
    memset(e, 0, sizeof(*e)); snprintf(e->name, sizeof(e->name), "%s", name);
    e->n_dims = n_dims; e->dims[0] = dims[0]; e->dims[1] = dims[1]; e->dims[2] = dims[2];
    e->ggml_type = ggml_type; e->buf = buf; e->nbytes = nbytes;
    return 1;
}

static int32_t q4g_collect_cb(void *ctx, const char *name, float *data, uint32_t rank, const uint32_t shape[3]) {
    q4g_wr_vec_t *v = (q4g_wr_vec_t *)ctx;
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
    else if (use_dt == KONT_DTYPE_Q4_0) qok = q4b_quant_ggml_q4_0(data, n_rows, cols, buf);
    else { for (size_t b = 0u; b < total / 32u; ++b) kont_quantize_f32_to_mxfp4_block(data + b * 32u, buf + b * 17u); }
    uint64_t dims[3] = { 0ULL, 0ULL, 0ULL };
    if (rank == 1u) { dims[0] = shape[0]; }
    else if (rank == 2u) { dims[0] = shape[1]; dims[1] = shape[0]; }
    else { dims[0] = shape[2]; dims[1] = shape[1]; dims[2] = shape[0]; }
    if (!qok || !q4g_wr_push(v, name, rank, dims, gtype, buf, nbytes)) { free(buf); return 0; }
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

    q4g_wr_vec_t vec = { NULL, 0u, 0u, weight_dtype };
    int ok = kont_qwen4_model_visit_weights(m, q4g_collect_cb, &vec);
    if (ok && cfg->ple_layer_id >= 0) {
        const uint16_t *bf16 = NULL; uint64_t rows = 0ULL;
        if (!kont_qwen4_model_ple_backing(m, &bf16, &rows)) ok = 0;
        else {
            const size_t nb = (size_t)rows * (size_t)cfg->ple_head_dim * sizeof(uint16_t);
            uint8_t *pbuf = (uint8_t *)malloc(nb ? nb : 1u);
            char pnm[96]; snprintf(pnm, sizeof(pnm), "layers.%d.ple.table.weight", cfg->ple_layer_id);
            const uint64_t dims[3] = { cfg->ple_head_dim, rows, 0ULL };
            if (!pbuf) ok = 0;
            else { memcpy(pbuf, bf16, nb); if (!q4g_wr_push(&vec, pnm, 2u, dims, GGML_TYPE_BF16, pbuf, nb)) { free(pbuf); ok = 0; } }
        }
    }
    char kinds[KONT_QWEN4_MAX_LAYERS + 1u];
    for (uint32_t l = 0u; l < cfg->n_layers; ++l) kinds[l] = cfg->layer_is_qsa[l] ? 'A' : 'S';
    kinds[cfg->n_layers] = '\0';
    uint64_t cur_off = 0ULL;
    for (uint32_t i = 0u; i < vec.n; ++i) {
        vec.arr[i].offset = cur_off;
        cur_off = (cur_off + (uint64_t)vec.arr[i].nbytes + (Q4B_GGUF_ALIGN - 1u)) & ~((uint64_t)Q4B_GGUF_ALIGN - 1u);
    }

    const size_t n_u32 = sizeof(k_q4g_u32_fields) / sizeof(k_q4g_u32_fields[0]);
    FILE *fp = ok ? fopen(gguf_path, "wb") : NULL;
    if (!fp) ok = 0;
    if (ok) {
        ok = gw_u32(fp, KONT_GGUF_MAGIC) && gw_u32(fp, 3u) &&
             gw_u64(fp, (uint64_t)vec.n) && gw_u64(fp, (uint64_t)n_u32 + 9ULL) &&
             gw_kv_str(fp, "general.architecture", "qwen4_moe") &&
             gw_kv_u32(fp, "general.alignment", Q4B_GGUF_ALIGN) &&
             gw_kv_raw(fp, "qwen4_moe.ple_layer_id", GGUF_TYPE_INT32, &cfg->ple_layer_id, 4u) &&
             gw_kv_raw(fp, "qwen4_moe.ple_seed", GGUF_TYPE_UINT64, &cfg->ple_seed, 8u) &&
             gw_kv_raw(fp, "qwen4_moe.eos_token_id", GGUF_TYPE_INT64, &cfg->eos_id, 8u) &&
             gw_kv_raw(fp, "qwen4_moe.attention.layer_norm_rms_epsilon", GGUF_TYPE_FLOAT32, &cfg->rms_eps, 4u) &&
             gw_kv_raw(fp, "qwen4_moe.rope.freq_base", GGUF_TYPE_FLOAT32, &cfg->rope_theta, 4u) &&
             gw_kv_u32(fp, "qwen4_moe.mtp_layers", cfg->has_mtp ? 1u : 0u) &&
             gw_kv_str(fp, "qwen4_moe.ssm.layer_kinds", kinds);
        for (size_t i = 0u; ok && i < n_u32; ++i) {
            char kbuf[96]; uint32_t val = 0u;
            snprintf(kbuf, sizeof(kbuf), "qwen4_moe.%s", k_q4g_u32_fields[i].suf);
            memcpy(&val, (const uint8_t *)cfg + k_q4g_u32_fields[i].off, sizeof(val));
            ok = gw_kv_u32(fp, kbuf, val);
        }
        for (uint32_t i = 0u; ok && i < vec.n; ++i) {
            const q4g_wr_ent_t *e = &vec.arr[i];
            ok = gw_str(fp, e->name) && gw_u32(fp, e->n_dims);
            for (uint32_t d = 0u; ok && d < e->n_dims; ++d) ok = gw_u64(fp, e->dims[d]);
            ok = ok && gw_u32(fp, e->ggml_type) && gw_u64(fp, e->offset);
        }
        static const uint8_t zpad[Q4B_GGUF_ALIGN] = {0};
        if (ok) {
            const long pos = ftell(fp);
            const size_t pad = (pos >= 0) ? (((size_t)Q4B_GGUF_ALIGN - ((size_t)pos & (Q4B_GGUF_ALIGN - 1u))) & (Q4B_GGUF_ALIGN - 1u)) : 0u;
            if (pos < 0 || !gw_raw(fp, zpad, pad)) ok = 0;
        }
        for (uint32_t i = 0u; ok && i < vec.n; ++i) {
            const q4g_wr_ent_t *e = &vec.arr[i];
            const size_t pad = ((size_t)Q4B_GGUF_ALIGN - (e->nbytes & (Q4B_GGUF_ALIGN - 1u))) & (Q4B_GGUF_ALIGN - 1u);
            if (!gw_raw(fp, e->buf, e->nbytes) || !gw_raw(fp, zpad, pad)) ok = 0;
        }
    }
    if (fp && fclose(fp) != 0) ok = 0;
    for (uint32_t i = 0u; i < vec.n; ++i) free(vec.arr[i].buf);
    free(vec.arr); kont_qwen4_model_destroy(m);
    return ok ? 1 : 0;
}

/* ---- 5. Zero-Copy `mmap` `qwen4_moe` GGUF v2/v3 Reader ---- */

typedef struct { const uint8_t *base; size_t size, pos; } q4g_cur_t;
typedef struct { int fd; void *mapped; size_t file_size; } q4g_owner_t;
typedef struct { char name[128]; uint32_t n_dims, ggml_type; uint64_t dims[4], offset; } q4g_td_t;
typedef struct { const q4g_td_t *ts; uint32_t n_ts, *ht, ht_cap; const uint8_t *data_base; size_t data_size; } q4g_ctx_t;

static void q4g_owner_destroy(void *ptr) {
    q4g_owner_t *o = (q4g_owner_t *)ptr;
    if (!o) return;
    if (o->mapped && o->file_size > 0u) (void)munmap(o->mapped, o->file_size);
    if (o->fd >= 0) (void)close(o->fd);
    free(o);
}
static int gr_bytes(q4g_cur_t *c, void *dst, size_t n) {
    if (!c || !kont_gguf_cursor_can_advance(c->pos, c->size, (uint64_t)n)) return 0;
    if (n > 0u) memcpy(dst, c->base + c->pos, n);
    c->pos += n; return 1;
}
static int gr_u32(q4g_cur_t *c, uint32_t *o) { return gr_bytes(c, o, 4u); }
static int gr_u64(q4g_cur_t *c, uint64_t *o) { return gr_bytes(c, o, 8u); }
static int gr_str(q4g_cur_t *c, char *o, size_t cap) {
    uint64_t n = 0ULL;
    if (!gr_u64(c, &n) || !kont_gguf_cursor_can_advance(c->pos, c->size, n)) return 0;
    if (o && cap > 0u) { const size_t cp = ((size_t)n < cap - 1u) ? (size_t)n : (cap - 1u); if (cp) memcpy(o, c->base + c->pos, cp); o[cp] = '\0'; }
    c->pos += (size_t)n; return 1;
}
static int gr_int(q4g_cur_t *c, uint32_t vt, int64_t *o) {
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
static int gr_skip(q4g_cur_t *c, uint32_t vt, uint32_t depth) {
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

static int q4b_resolve_wbt_name(const char *canonical_name, int is_st, char *out_name, size_t cap, uint32_t attempt_k) {
    if (!canonical_name || !out_name || !cap || kont_weight_binding_active_generation() == 0u) return 0;
    static const struct { const char *k; uint16_t r; } kg[] = {
        {"model.embed_tokens.weight", KONT_WROLE_TOK_EMBED}, {"embed_tokens.weight", KONT_WROLE_TOK_EMBED},
        {"lm_head.weight", KONT_WROLE_LM_HEAD},
        {"model.hyper_connection_mixer.hc_norm.weight", KONT_WROLE_HC_FINAL_NORM}, {"final_hc.hc_norm.weight", KONT_WROLE_HC_FINAL_NORM}, {"final_hc.norm.weight", KONT_WROLE_HC_FINAL_NORM},
        {"model.hyper_connection_mixer.w_down.weight", KONT_WROLE_HC_FINAL_DOWN}, {"final_hc.w_down.weight", KONT_WROLE_HC_FINAL_DOWN}, {"final_hc.down.weight", KONT_WROLE_HC_FINAL_DOWN},
        {"model.hyper_connection_mixer.w_up.weight", KONT_WROLE_HC_FINAL_UP}, {"final_hc.w_up.weight", KONT_WROLE_HC_FINAL_UP}, {"final_hc.up.weight", KONT_WROLE_HC_FINAL_UP},
        {"mtp.fc.weight", KONT_WROLE_MTP_FC}, {"mtp.norm_emb.weight", KONT_WROLE_MTP_NORM_EMB}, {"mtp.pre_fc_norm_embedding.weight", KONT_WROLE_MTP_NORM_EMB},
        {"mtp.norm_hid.weight", KONT_WROLE_MTP_NORM_HID}, {"mtp.pre_fc_norm_hidden.weight", KONT_WROLE_MTP_NORM_HID}
    };
    enum { Q4M_ALL = KONT_WLMASK_GQA | KONT_WLMASK_SSM | KONT_WLMASK_MOE, Q4M_PLE = Q4M_ALL | KONT_WLMASK_GLOBAL };
    static const struct { const char *k; uint16_t r; uint32_t m; } kl[] = {
        {"ple.table.weight", KONT_WROLE_PLE_TABLE, Q4M_PLE}, {"ple.proj.weight", KONT_WROLE_PLE_PROJ, Q4M_PLE},
        {"hc_attn_norm.weight", KONT_WROLE_HC_ATTN_NORM, Q4M_ALL}, {"attn_hc.norm.weight", KONT_WROLE_HC_ATTN_NORM, Q4M_ALL},
        {"hc_attn_down.weight", KONT_WROLE_HC_ATTN_DOWN, Q4M_ALL}, {"attn_hc.down.weight", KONT_WROLE_HC_ATTN_DOWN, Q4M_ALL},
        {"hc_attn_up.weight", KONT_WROLE_HC_ATTN_UP, Q4M_ALL}, {"attn_hc.up.weight", KONT_WROLE_HC_ATTN_UP, Q4M_ALL},
        {"hc_attn_inject.weight", KONT_WROLE_HC_ATTN_INJECT, Q4M_ALL}, {"attn_hc.inject.weight", KONT_WROLE_HC_ATTN_INJECT, Q4M_ALL},
        {"hc_moe_norm.weight", KONT_WROLE_HC_MLP_NORM, Q4M_ALL}, {"mlp_hc.norm.weight", KONT_WROLE_HC_MLP_NORM, Q4M_ALL},
        {"hc_moe_down.weight", KONT_WROLE_HC_MLP_DOWN, Q4M_ALL}, {"mlp_hc.down.weight", KONT_WROLE_HC_MLP_DOWN, Q4M_ALL},
        {"hc_moe_up.weight", KONT_WROLE_HC_MLP_UP, Q4M_ALL}, {"mlp_hc.up.weight", KONT_WROLE_HC_MLP_UP, Q4M_ALL},
        {"hc_moe_inject.weight", KONT_WROLE_HC_MLP_INJECT, Q4M_ALL}, {"mlp_hc.inject.weight", KONT_WROLE_HC_MLP_INJECT, Q4M_ALL},
        {"self_attn.q_proj.weight", KONT_WROLE_ATTN_Q, KONT_WLMASK_GQA}, {"self_attn.k_proj.weight", KONT_WROLE_ATTN_K, KONT_WLMASK_GQA},
        {"self_attn.v_proj.weight", KONT_WROLE_ATTN_V, KONT_WLMASK_GQA}, {"self_attn.o_proj.weight", KONT_WROLE_ATTN_O, KONT_WLMASK_GQA},
        {"self_attn.q_norm.weight", KONT_WROLE_ATTN_Q_NORM, KONT_WLMASK_GQA}, {"self_attn.k_norm.weight", KONT_WROLE_ATTN_K_NORM, KONT_WLMASK_GQA},
        {"self_attn.index_qk_proj.weight", KONT_WROLE_QSA_INDEX_QK, KONT_WLMASK_GQA}, {"self_attn.index_q_ln.weight", KONT_WROLE_QSA_INDEX_Q_LN, KONT_WLMASK_GQA}, {"self_attn.index_k_ln.weight", KONT_WROLE_QSA_INDEX_K_LN, KONT_WLMASK_GQA},
        {"linear_attn.qkv_proj.weight", KONT_WROLE_SSM_QKV, KONT_WLMASK_SSM}, {"linear_attn.in_proj_qkv.weight", KONT_WROLE_SSM_QKV, KONT_WLMASK_SSM},
        {"linear_attn.z_proj.weight", KONT_WROLE_SSM_Z, KONT_WLMASK_SSM}, {"linear_attn.in_proj_z.weight", KONT_WROLE_SSM_Z, KONT_WLMASK_SSM},
        {"linear_attn.a_proj.weight", KONT_WROLE_SSM_A, KONT_WLMASK_SSM}, {"linear_attn.in_proj_a.weight", KONT_WROLE_SSM_A, KONT_WLMASK_SSM},
        {"linear_attn.b_proj.weight", KONT_WROLE_SSM_B, KONT_WLMASK_SSM}, {"linear_attn.in_proj_b.weight", KONT_WROLE_SSM_B, KONT_WLMASK_SSM},
        {"linear_attn.o_proj.weight", KONT_WROLE_SSM_OUT, KONT_WLMASK_SSM}, {"linear_attn.out_proj.weight", KONT_WROLE_SSM_OUT, KONT_WLMASK_SSM},
        {"linear_attn.conv1d.weight", KONT_WROLE_SSM_CONV1D, KONT_WLMASK_SSM}, {"linear_attn.A_log", KONT_WROLE_SSM_A_BIAS, KONT_WLMASK_SSM},
        {"linear_attn.dt_bias", KONT_WROLE_SSM_A_SCALE, KONT_WLMASK_SSM}, {"linear_attn.norm.weight", KONT_WROLE_SSM_NORM, KONT_WLMASK_SSM},
        {"mlp.router.weight", KONT_WROLE_MOE_ROUTER, Q4M_ALL}, {"mlp.gate.weight", KONT_WROLE_MOE_ROUTER, Q4M_ALL},
        {"mlp.experts.gate_proj.weight", KONT_WROLE_MOE_GATE, Q4M_ALL}, {"mlp.experts.up_proj.weight", KONT_WROLE_MOE_UP, Q4M_ALL},
        {"mlp.experts.down_proj.weight", KONT_WROLE_MOE_DOWN, Q4M_ALL}, {"mlp.shared_expert.gate_proj.weight", KONT_WROLE_MOE_SH_GATE, Q4M_ALL},
        {"mlp.shared_expert.up_proj.weight", KONT_WROLE_MOE_SH_UP, Q4M_ALL}, {"mlp.shared_expert.down_proj.weight", KONT_WROLE_MOE_SH_DOWN, Q4M_ALL},
        {"mlp.shared_expert_gate.weight", KONT_WROLE_MOE_SH_GATE_SC, Q4M_ALL}
    };
    uint16_t role = 0u; uint32_t lidx = 0u, lmask = 0u; int mapped = 0;
    const char *p = (strncmp(canonical_name, "model.layers.", 13u) == 0) ? (canonical_name + 13u)
                  : ((strncmp(canonical_name, "layers.", 7u) == 0) ? (canonical_name + 7u) : NULL);
    if (p && isdigit((unsigned char)*p)) {
        while (isdigit((unsigned char)*p)) { lidx = lidx * 10u + (uint32_t)(*p - '0'); ++p; }
        if (*p++ == '.') for (size_t i = 0u; i < sizeof(kl) / sizeof(kl[0]); ++i) if (strcmp(p, kl[i].k) == 0) { role = kl[i].r; lmask = kl[i].m; mapped = 1; break; }
    } else for (size_t i = 0u; i < sizeof(kg) / sizeof(kg[0]); ++i) if (strcmp(canonical_name, kg[i].k) == 0) { role = kg[i].r; lmask = KONT_WLMASK_GLOBAL; mapped = 1; break; }
    if (!mapped) return 0;
    const kont_weight_binding_entry_t *e = kont_weight_binding_nth_match(kont_weight_binding_active_get(), role, lmask, is_st, attempt_k);
    if (!e) return 0;
    const char *pat = is_st ? e->st_pat : e->gguf_pat;
    return (pat && pat[0] && kont_weight_binding_format2(pat, lidx, 0u, out_name, cap)) ? 1 : 0;
}

static const q4g_td_t *q4g_find_raw(const q4g_ctx_t *ctx, const char *name) {
    if (!ctx || !ctx->ht || !ctx->ht_cap || !name) return NULL;
    const uint32_t mask = ctx->ht_cap - 1u;
    for (uint32_t p = 0u, pos = (uint32_t)(q4b_fnv1a(name) & (uint64_t)mask); p < ctx->ht_cap; ++p, pos = (pos + 1u) & mask) {
        const uint32_t idx = ctx->ht[pos];
        if (idx == UINT32_MAX) return NULL;
        if (strcmp(ctx->ts[idx].name, name) == 0) return &ctx->ts[idx];
    }
    return NULL;
}

static const q4g_td_t *q4g_find(const q4g_ctx_t *ctx, const char *name) {
    char wname[160];
    if (kont_weight_binding_active_generation() > 0u && q4b_resolve_wbt_name(name, 0, wname, sizeof(wname), 0u)) {
        uint32_t k = 0u;
        do {
            const q4g_td_t *td = q4g_find_raw(ctx, wname);
            if (td) return td;
        } while (q4b_resolve_wbt_name(name, 0, wname, sizeof(wname), ++k));
        return NULL;
    }
    return q4g_find_raw(ctx, name);
}

static int32_t q4g_fill_weight(void *vctx, const char *name, float *dst, uint32_t rank, const uint32_t shape[3]) {
    const q4g_ctx_t *ctx = (const q4g_ctx_t *)vctx;
    const q4g_td_t *td = q4g_find(ctx, name);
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
    else if (td->ggml_type == GGML_TYPE_Q4_0) q4b_dequant_ggml_q4_0(src, cnt / 32u, dst);
    else kont_dequant_mxfp4_row(src, dst, cnt);
    return 1;
}

static int32_t q4g_qfill_weight(void *vctx, const char *name, uint32_t rows, uint32_t cols,
                                kont_qwen4_quant_mat_t *out_qmat) {
    const q4g_ctx_t *ctx = (const q4g_ctx_t *)vctx;
    const q4g_td_t *td = q4g_find(ctx, name);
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
    q4g_owner_t *own = (mp != MAP_FAILED) ? (q4g_owner_t *)calloc(1u, sizeof(*own)) : NULL;
    if (!own) { if (mp != MAP_FAILED) munmap(mp, fsz); close(fd); return NULL; }
    own->fd = fd; own->mapped = mp; own->file_size = fsz;

    q4g_td_t *ts = NULL; uint32_t *ht = NULL;
    q4g_cur_t cur = { (const uint8_t *)mp, fsz, 0u };
    uint32_t magic = 0u, ver = 0u, alignment = Q4B_GGUF_ALIGN;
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
    const size_t n_u32 = sizeof(k_q4g_u32_fields) / sizeof(k_q4g_u32_fields[0]);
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
                if (strcmp(s, k_q4g_u32_fields[u].suf) == 0) {
                    if (!gr_int(&cur, vt, &iv) || iv < 0 || iv > (int64_t)UINT32_MAX) goto fail;
                    const uint32_t v32 = (uint32_t)iv;
                    memcpy((uint8_t *)&cfg + k_q4g_u32_fields[u].off, &v32, sizeof(v32));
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

    if (!(ts = (q4g_td_t *)calloc((size_t)tcnt, sizeof(*ts)))) goto fail;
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
        uint32_t pos = (uint32_t)(q4b_fnv1a(ts[i].name) & (uint64_t)(hcap - 1u));
        while (ht[pos] != UINT32_MAX) { if (strcmp(ts[ht[pos]].name, ts[i].name) == 0) goto fail; pos = (pos + 1u) & (hcap - 1u); }
        ht[pos] = i;
    }

    q4g_ctx_t gctx = { ts, (uint32_t)tcnt, ht, hcap, (const uint8_t *)mp + data_off, fsz - data_off };
    kont_dtype_t primary_dt = KONT_DTYPE_F32;
    const q4g_td_t *td_emb = q4g_find(&gctx, "model.embed_tokens.weight");
    if (td_emb) (void)ggml_type_to_kont_dtype(td_emb->ggml_type, &primary_dt);

    const void *ple_base = NULL; uint64_t ple_bytes = 0ULL, ple_rows = 0ULL;
    if (cfg.ple_layer_id >= 0) {
        char pn1[96], pn2[96];
        snprintf(pn1, sizeof(pn1), "layers.%d.ple.table.weight", cfg.ple_layer_id);
        snprintf(pn2, sizeof(pn2), "model.layers.%d.ple.table.weight", cfg.ple_layer_id);
        const q4g_td_t *pt = q4g_find(&gctx, pn1);
        if (!pt) pt = q4g_find(&gctx, pn2);
        uint64_t elems = 0ULL, bytes = 0ULL;
        if (!pt || pt->ggml_type != GGML_TYPE_BF16 || pt->n_dims != 2u ||
            pt->dims[0] != (uint64_t)cfg.ple_head_dim || pt->dims[1] == 0ULL ||
            !kont_mul_u64_checked(pt->dims[0], pt->dims[1], &elems) ||
            !kont_mul_u64_checked(elems, 2ULL, &bytes) ||
            pt->offset > (uint64_t)gctx.data_size || bytes > (uint64_t)gctx.data_size - pt->offset) goto fail;
        ple_base = gctx.data_base + (size_t)pt->offset; ple_bytes = bytes; ple_rows = pt->dims[1];
    }

    kont_qwen4_model_t *qm = kont_qwen4_model_create_from_loader_ex(
        &cfg, q4g_fill_weight, q4g_qfill_weight, &gctx, ple_base, ple_bytes, ple_rows, Q4B_PLE_HOT_CAP,
        own->fd, own, q4g_owner_destroy);
    free(ht); free(ts);
    if (!qm) { q4g_owner_destroy(own); return NULL; }
    kont_qwen4_model_set_mmap_backing(qm, mp, fsz);
    kont_model_t *m = kont_qwen4_wrap_kont_model(qm, primary_dt, opts->tokens_per_block, path);
    if (!m) { kont_qwen4_model_destroy(qm); return NULL; }
    return m;
fail:
    free(ht); free(ts); q4g_owner_destroy(own); return NULL;
}

/* ---- 6. End-to-End Main-Engine Self-Verifier (Safetensors + Q4_0 GGUF + MXFP4 GGUF) ---- */

static int q4b_check_geom_and_mtp(const kont_model_t *m, const kont_qwen4_config_t *cfg, const float *hid, int32_t root_tok, kont_dtype_t exp_dt, int chk_dt) {
    if (!m || !m->qwen4_model || kont_model_state_kind(m) != (uint32_t)KONT_STATE_SSM_SNAPSHOT || kont_model_ssm_decoupled(m) != 1u ||
        kont_model_n_routed_experts(m) != cfg->n_routed_experts || kont_model_has_mtp_head(m) != 1u || kont_model_kv_block_bytes(m) == 0u ||
        kont_model_ssm_pool_slot_bytes(m) == 0u || (chk_dt && kont_model_weight_dtype(m) != (uint32_t)exp_dt)) return 0;
    int32_t api_toks[4] = {0}, ref_toks[4] = {0}; uint32_t pref = 0u; int32_t exp_n = 0;
    const int32_t n_api = kont_model_mtp_propose_tokens(m, hid, root_tok, 4u, (int32_t)cfg->eos_id, api_toks);
    const int32_t n_ref = kont_qwen4_mtp_propose_f32(m->qwen4_model, hid, root_tok, -1, -1, 4u, ref_toks, &pref);
    if (n_ref != 4 || pref == 0u) return 0;
    for (int32_t i = 0; i < n_ref && ref_toks[i] != (int32_t)cfg->eos_id; ++i) exp_n++;
    if (n_api != exp_n || (exp_n > 0 && memcmp(api_toks, ref_toks, (size_t)exp_n * sizeof(int32_t)) != 0)) return 0;
    kont_qwen4_ple_strata_t *ps = kont_qwen4_model_ple_strata(m->qwen4_model); kont_qwen4_ple_stats_t pst;
    if (!ps) return 0;
    kont_qwen4_ple_strata_get_stats(ps, &pst); return (pst.cold_prefetches > 0ULL) ? 1 : 0;
}

static int q4b_check_quant_gguf_fwd(const kont_model_t *m, const float *ref_logits, const int32_t *toks, uint32_t n_toks, uint32_t V, float max_err) {
    uint32_t qt = 0u; uint64_t qb = 0ULL, f32b = 0ULL;
    kont_qwen4_model_quant_stats(m->qwen4_model, &qt, &qb, &f32b);
    if (qt == 0u || qb == 0ULL || f32b != 0ULL) return 0;
    kont_qwen4_session_t *s1 = kont_qwen4_session_create(m->qwen4_model, 32u), *s2 = kont_qwen4_session_create(m->qwen4_model, 32u);
    float *l1 = (float *)malloc((size_t)V * sizeof(float)), *l2 = (float *)malloc((size_t)V * sizeof(float));
    int ok = (s1 && s2 && l1 && l2);
    for (uint32_t t = 0u; ok && t < n_toks; ++t) {
        const int32_t t1 = kont_qwen4_forward_step_f32(m->qwen4_model, s1, toks[t], NULL, l1);
        const int32_t t2 = kont_qwen4_forward_step_f32(m->qwen4_model, s2, toks[t], NULL, l2);
        if (t1 < 0 || t1 != t2 || memcmp(l1, l2, (size_t)V * sizeof(float)) != 0) ok = 0;
    }
    if (ok) {
        float worst = 0.0f;
        for (uint32_t v = 0u; v < V; ++v) { if (!isfinite(l1[v])) { ok = 0; break; } const float d = fabsf(l1[v] - ref_logits[v]); if (d > worst) worst = d; }
        kont_qwen4_ple_strata_t *ps = kont_qwen4_model_ple_strata(m->qwen4_model); kont_qwen4_ple_stats_t pst = {0};
        if (worst > max_err || !ps) ok = 0; else { kont_qwen4_ple_strata_get_stats(ps, &pst); if (pst.cold_reads == 0ULL) ok = 0; }
    }
    free(l1); free(l2); kont_qwen4_session_destroy(s1); kont_qwen4_session_destroy(s2); return ok;
}

static void q4b_rm(const char *dir, const char *f) { char p[1024]; if (q4b_join(p, sizeof(p), dir, f)) (void)unlink(p); }

int32_t kont_verify_qwen4_moe_main_engine_0ulp(const char *tmp_dir) {
    if (!tmp_dir || !tmp_dir[0]) return 0;
    const int created_root = (mkdir(tmp_dir, 0755) == 0);
    if (!created_root && errno != EEXIST) return 0;
    char d_st[1024], p_q4[1024], p_mx[1024];
    if (!q4b_join(d_st, sizeof(d_st), tmp_dir, "qwen4_st") || !q4b_join(p_q4, sizeof(p_q4), tmp_dir, "qwen4_q4_0.gguf") || !q4b_join(p_mx, sizeof(p_mx), tmp_dir, "qwen4_mxfp4.gguf")) return 0;
    const kont_qwen4_config_t cfg = { 4u, 64u, 4u, 32u, 1, 16u, 1234ULL, 4u, 2u, 32u, 16u, 4u, 4u, 32u, 8u, 1u, 0u, 2u, 4u, 32u, 4u, 8u, 2u, 64u, 64u, 128u, 127LL, 1e-6f, 1e7f, 1u, { 0u, 0u, 0u, 1u } };
    const uint64_t seed = 0x3D014E71ULL; const int32_t toks[6] = { 3, 17, 42, 9, 65, 11 };
    int ok = kont_qwen4_emit_synthetic_safetensors_dir(d_st, &cfg, seed) && kont_qwen4_emit_synthetic_gguf(p_q4, &cfg, KONT_DTYPE_Q4_0, seed) && kont_qwen4_emit_synthetic_gguf(p_mx, &cfg, KONT_DTYPE_MXFP4, seed);
    kont_qwen4_model_t *ref_m = ok ? kont_qwen4_model_create_synthetic(&cfg, seed) : NULL;
    kont_model_t *m_st = ok ? kont_model_load(d_st, "auto", "auto", 16u) : NULL, *m_q4 = ok ? kont_model_load(p_q4, "auto", "auto", 16u) : NULL, *m_mx = ok ? kont_model_load(p_mx, "auto", "auto", 16u) : NULL;
    if (!ref_m || !m_st || !m_q4 || !m_mx || !m_st->qwen4_model) ok = 0;
    float ref_h[64], st_h[64], ref_l[128], st_l[128]; int32_t last_tok = 0;
    if (ok) {
        kont_qwen4_session_t *rs = kont_qwen4_session_create(ref_m, 32u), *ss = kont_qwen4_session_create(m_st->qwen4_model, 32u);
        if (!rs || !ss) ok = 0;
        for (uint32_t t = 0u; ok && t < 6u; ++t) {
            const int32_t rn = kont_qwen4_forward_step_f32(ref_m, rs, toks[t], ref_h, ref_l), sn = kont_qwen4_forward_step_f32(m_st->qwen4_model, ss, toks[t], st_h, st_l);
            if (rn < 0 || rn != sn || memcmp(ref_h, st_h, sizeof(ref_h)) || memcmp(ref_l, st_l, sizeof(ref_l))) ok = 0;
            last_tok = rn;
        }
        kont_qwen4_session_destroy(rs); kont_qwen4_session_destroy(ss);
    }
    if (ok) ok = q4b_check_geom_and_mtp(m_st, &cfg, st_h, last_tok, KONT_DTYPE_F16, 0) && q4b_check_geom_and_mtp(m_q4, &cfg, ref_h, last_tok, KONT_DTYPE_Q4_0, 1) &&
                 q4b_check_geom_and_mtp(m_mx, &cfg, ref_h, last_tok, KONT_DTYPE_MXFP4, 1) && q4b_check_quant_gguf_fwd(m_q4, ref_l, toks, 6u, cfg.vocab_size, 2.0f) &&
                 q4b_check_quant_gguf_fwd(m_mx, ref_l, toks, 6u, cfg.vocab_size, 2.0f);
    kont_model_destroy(m_st); kont_model_destroy(m_q4); kont_model_destroy(m_mx); kont_qwen4_model_destroy(ref_m);
    q4b_rm(d_st, "config.json"); q4b_rm(d_st, "model.safetensors.index.json"); q4b_rm(d_st, "model-00001-of-00002.safetensors"); q4b_rm(d_st, "model-00002-of-00002.safetensors");
    (void)rmdir(d_st); (void)unlink(p_q4); (void)unlink(p_mx);
    if (created_root) (void)rmdir(tmp_dir);
    return ok ? 1 : 0;
}
