/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-blind portable POSIX C11 graph execution & configuration parser:
 * fail-closed JSON config parser, page-aligned allocator, zero-copy quantized
 * matvec, direct batch execution, and unified cross-backend 0-ULP verifiers.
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

#include "kont_internal.h"
#include "kont_plan_bytecode.h"
#include "kont_qwen4_engine.h"
#include "kont_qwen4_loader.h"

#include <ctype.h>
#include <errno.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* =========================================================================
 * 1. Scoped Fail-Closed JSON Config Parser
 * ========================================================================= */

static const char *js_ws(const char *p, const char *e) { while (p < e && isspace((unsigned char)*p)) ++p; return p; }
static const char *js_str(const char *p, const char *e) { if (p >= e || *p != '"') return NULL; for (++p; p < e; ++p) { if (*p == '\\') { if (++p >= e) return NULL; } else if (*p == '"') return p + 1; } return NULL; }
static const char *js_val(const char *p, const char *e) {
    p = js_ws(p, e); if (p >= e) return NULL;
    if (*p == '"') return js_str(p, e);
    if (*p == '{' || *p == '[') {
        const char o = *p, cl = (*p == '{') ? '}' : ']';
        for (int d = 0; p < e; ++p) { if (*p == '"') { if (!(p = js_str(p, e))) return NULL; --p; } else if (*p == o) ++d; else if (*p == cl && --d == 0) return p + 1; }
        return NULL;
    }
    while (p < e && *p != ',' && *p != '}' && *p != ']' && !isspace((unsigned char)*p)) ++p;
    return p;
}
static int js_key(const char *os, const char *oe, const char *k, const char **vs, const char **ve) {
    const size_t kl = strlen(k); const char *p = js_ws(os, oe); if (p >= oe || *p != '{') return 0;
    for (p = js_ws(p + 1, oe); p < oe && *p != '}';) {
        const char *ks = p + 1, *ke = js_str(p, oe); if (!ke) return 0;
        p = js_ws(ke, oe); if (p >= oe || *p != ':') return 0;
        const char *v0 = js_ws(p + 1, oe), *v1 = js_val(v0, oe); if (!v1) return 0;
        if ((size_t)(ke - 1 - ks) == kl && !memcmp(ks, k, kl)) { *vs = v0; *ve = v1; return 1; }
        p = js_ws(v1, oe); if (p < oe && *p == ',') p = js_ws(p + 1, oe);
    }
    return 0;
}
static int js_eq(const char *vs, const char *ve, const char *lit) { const size_t n = strlen(lit); return (size_t)(ve - vs) == n + 2u && vs[0] == '"' && ve[-1] == '"' && !memcmp(vs + 1, lit, n); }
static int js_num(const char *os, const char *oe, const char *k, int is_f, int64_t *oi, float *of) {
    const char *vs, *ve; char b[64], *ep = NULL;
    if (!js_key(os, oe, k, &vs, &ve) || vs >= ve || *vs == '"' || *vs == '[' || *vs == '{' || *vs == 'n') return 0;
    const size_t n = (size_t)(ve - vs); if (!n || n >= 64u) return 0;
    memcpy(b, vs, n); b[n] = '\0';
    if (is_f) { const float v = strtof(b, &ep); if (!ep || *ep || !isfinite(v)) return 0; *of = v; return 1; }
    const long long v = strtoll(b, &ep, 10); if (!ep || *ep) return 0;
    *oi = (int64_t)v; return 1;
}
static int js_u32(const char *os, const char *oe, const char *k, uint32_t *o) { int64_t v = 0; if (!js_num(os, oe, k, 0, &v, NULL) || v < 0 || v > (int64_t)UINT32_MAX) return 0; *o = (uint32_t)v; return 1; }
static int q4_valid_cfg(const kont_qwen4_config_t *c) {
    return c && c->n_layers >= 1u && c->n_layers <= KONT_QWEN4_MAX_LAYERS &&
           c->hidden_dim && !(c->hidden_dim & 1u) && c->hc_count == KONT_QWEN4_HC_COUNT && c->hc_lowrank &&
           c->ple_layer_id >= -1 && c->ple_layer_id < (int32_t)c->n_layers && (c->ple_layer_id < 0 || c->ple_head_dim) &&
           c->n_q_heads && c->n_kv_heads && !(c->n_q_heads % c->n_kv_heads) && c->head_dim &&
           c->rotary_dim <= c->head_dim && !(c->rotary_dim & 1u) && c->qsa_compress_ratio == KONT_QWEN4_QSA_COMPRESS_RATIO &&
           c->qsa_idx_heads && c->qsa_idx_dim && c->rotary_dim <= c->qsa_idx_dim && c->qsa_budget >= c->qsa_compress_ratio &&
           c->gdn_n_k_heads && c->gdn_n_v_heads && !(c->gdn_n_v_heads % c->gdn_n_k_heads) && c->gdn_head_dim &&
           c->gdn_conv_kernel >= 1u && c->gdn_conv_kernel <= 16u && c->n_routed_experts && c->n_experts_per_tok &&
           c->n_experts_per_tok <= c->n_routed_experts && c->moe_ffn_dim && c->shared_ffn_dim && c->vocab_size &&
           c->rms_eps > 0.0f && c->rope_theta > 0.0f;
}

int32_t kont_qwen4_parse_config_json(const char *json, kont_qwen4_config_t *o) {
    if (!json || !o) return 0;
    memset(o, 0, sizeof(*o));
    const char *e = json + strlen(json), *s = js_ws(json, e), *oe = js_val(s, e), *vs = NULL, *ve = NULL;
    if (!oe || *s != '{' || !js_key(s, oe, "model_type", &vs, &ve) || !js_eq(vs, ve, "qwen4_moe")) return 0;
    const char *ts = s, *te = oe;
    if (js_key(s, oe, "text_config", &vs, &ve)) {
        const char *ms, *me; if (*vs != '{') return 0;
        ts = vs; te = ve;
        if (js_key(ts, te, "model_type", &ms, &me) && !js_eq(ms, me, "qwen4_moe_text") && !js_eq(ms, me, "qwen4_moe")) return 0;
    }
    o->hc_count = KONT_QWEN4_HC_COUNT; o->ple_layer_id = -1; o->ple_head_dim = KONT_QWEN4_PLE_HEAD_DIM;
    o->ple_seed = KONT_QWEN4_PLE_DEFAULT_SEED; o->qsa_compress_ratio = KONT_QWEN4_QSA_COMPRESS_RATIO;
    o->qsa_idx_heads = KONT_QWEN4_QSA_INDEXER_HEADS; o->qsa_idx_dim = KONT_QWEN4_QSA_INDEXER_HEAD_DIM;
    o->qsa_budget = KONT_QWEN4_QSA_DEFAULT_BUDGET * KONT_QWEN4_QSA_COMPRESS_RATIO;
    o->gdn_conv_kernel = 4u; o->eos_id = KONT_QWEN4_PLE_DEFAULT_EOS; o->rms_eps = 1e-6f; o->rope_theta = 1e7f;
    struct { const char *k; uint32_t *d; int req; } f[] = {
        {"num_hidden_layers",&o->n_layers,1},{"hidden_size",&o->hidden_dim,1},{"hc_lowrank",&o->hc_lowrank,1},
        {"num_attention_heads",&o->n_q_heads,1},{"num_key_value_heads",&o->n_kv_heads,1},{"head_dim",&o->head_dim,1},
        {"linear_num_key_heads",&o->gdn_n_k_heads,1},{"linear_num_value_heads",&o->gdn_n_v_heads,1},
        {"linear_key_head_dim",&o->gdn_head_dim,1},{"num_experts",&o->n_routed_experts,1},
        {"num_experts_per_tok",&o->n_experts_per_tok,1},{"moe_intermediate_size",&o->moe_ffn_dim,1},
        {"shared_expert_intermediate_size",&o->shared_ffn_dim,1},{"vocab_size",&o->vocab_size,1},
        {"linear_conv_kernel_dim",&o->gdn_conv_kernel,0},{"indexer_compress_ratio",&o->qsa_compress_ratio,0},
        {"indexer_n_heads",&o->qsa_idx_heads,0},{"indexer_head_dim",&o->qsa_idx_dim,0},
        {"indexer_budget",&o->qsa_budget,0},{"qsa_sink",&o->qsa_sink,0},{"qsa_local",&o->qsa_local,0}
    };
    for (size_t i = 0u; i < sizeof(f) / sizeof(f[0]); ++i) if (!js_u32(ts, te, f[i].k, f[i].d) && f[i].req) return 0;
    uint32_t vhd = 0u, pe = 0u, ml = 0u, fi = 4u; int64_t t64 = 0; float prf = 1.0f;
    if (js_key(ts, te, "hc_count", &vs, &ve) && !js_u32(ts, te, "hc_count", &o->hc_count)) return 0;
    if (js_u32(ts, te, "linear_value_head_dim", &vhd) && vhd != o->gdn_head_dim) return 0;
    (void)js_num(ts, te, "rms_norm_eps", 1, NULL, &o->rms_eps);
    (void)js_num(ts, te, "eos_token_id", 0, &o->eos_id, NULL);
    if (js_num(ts, te, "seed", 0, &t64, NULL) && t64 >= 0) o->ple_seed = (uint64_t)t64;
    if (js_u32(ts, te, "ple_embed_dim", &pe)) { if (!pe || (pe % KONT_QWEN4_PLE_TOTAL_HEADS)) return 0; o->ple_head_dim = pe / KONT_QWEN4_PLE_TOTAL_HEADS; }
    (void)js_u32(ts, te, "ple_head_dim", &o->ple_head_dim);
    const char *rs = NULL, *re = NULL; const int hrp = js_key(ts, te, "rope_parameters", &rs, &re) && *rs == '{';
    if (!js_num(ts, te, "partial_rotary_factor", 1, NULL, &prf) && hrp) (void)js_num(rs, re, "partial_rotary_factor", 1, NULL, &prf);
    if (!js_num(ts, te, "rope_theta", 1, NULL, &o->rope_theta) && hrp) (void)js_num(rs, re, "rope_theta", 1, NULL, &o->rope_theta);
    o->rotary_dim = (uint32_t)lrintf(prf * (float)o->head_dim); (void)js_u32(ts, te, "rotary_dim", &o->rotary_dim);
    if (js_key(ts, te, "ple_layer_ids", &vs, &ve)) {
        if (*vs != '[') return 0;
        const char *p = js_ws(vs + 1, ve);
        if (p < ve && *p != ']') {
            char *ep = NULL; const long long id1 = strtoll(p, &ep, 10);
            if (!ep || ep == p || id1 < 1 || id1 > (long long)o->n_layers) return 0;
            o->ple_layer_id = (int32_t)(id1 - 1);
        }
    }
    if (js_u32(ts, te, "mtp_num_hidden_layers", &ml) ||
        (js_key(ts, te, "mtp", &vs, &ve) && *vs == '{' && js_u32(vs, ve, "num_hidden_layers", &ml)))
        o->has_mtp = ml > 0u;
    if (js_key(ts, te, "layer_types", &vs, &ve)) {
        if (*vs != '[') return 0;
        uint32_t idx = 0u;
        for (const char *p = js_ws(vs + 1, ve); p < ve && *p != ']';) {
            const char *q = js_str(p, ve); if (!q || idx >= KONT_QWEN4_MAX_LAYERS) return 0;
            if (js_eq(p, q, "full_attention")) o->layer_is_qsa[idx++] = 1u;
            else if (js_eq(p, q, "linear_attention")) o->layer_is_qsa[idx++] = 0u;
            else return 0;
            p = js_ws(q, ve); if (p < ve && *p == ',') p = js_ws(p + 1, ve);
        }
        if (idx != o->n_layers) return 0;
    } else {
        (void)js_u32(ts, te, "full_attention_interval", &fi);
        if (!fi || o->n_layers > KONT_QWEN4_MAX_LAYERS) return 0;
        for (uint32_t l = 0u; l < o->n_layers; ++l) o->layer_is_qsa[l] = (((l + 1u) % fi) == 0u) ? 1u : 0u;
    }
    return q4_valid_cfg(o) ? 1 : 0;
}

int32_t kont_qwen4_config_from_wire(const uint32_t u32_25[25],
                                    int64_t eos_id, uint64_t ple_seed,
                                    float rms_eps, float rope_theta,
                                    const uint8_t *layer_is_qsa, uint32_t layer_is_qsa_len,
                                    kont_qwen4_config_t *o) {
    if (!u32_25 || !layer_is_qsa || !o || !isfinite(rms_eps) || !isfinite(rope_theta)) return 0;
    memset(o, 0, sizeof(*o));
    o->n_layers = u32_25[0]; o->hidden_dim = u32_25[1]; o->hc_count = u32_25[2];
    o->hc_lowrank = u32_25[3]; o->ple_layer_id = (int32_t)u32_25[4]; o->ple_head_dim = u32_25[5];
    o->n_q_heads = u32_25[6]; o->n_kv_heads = u32_25[7]; o->head_dim = u32_25[8];
    o->rotary_dim = u32_25[9]; o->qsa_compress_ratio = u32_25[10]; o->qsa_idx_heads = u32_25[11];
    o->qsa_idx_dim = u32_25[12]; o->qsa_budget = u32_25[13]; o->qsa_sink = u32_25[14];
    o->qsa_local = u32_25[15]; o->gdn_n_k_heads = u32_25[16]; o->gdn_n_v_heads = u32_25[17];
    o->gdn_head_dim = u32_25[18]; o->gdn_conv_kernel = u32_25[19]; o->n_routed_experts = u32_25[20];
    o->n_experts_per_tok = u32_25[21]; o->moe_ffn_dim = u32_25[22]; o->shared_ffn_dim = u32_25[23];
    o->vocab_size = u32_25[24];
    o->eos_id = eos_id; o->ple_seed = ple_seed; o->rms_eps = rms_eps; o->rope_theta = rope_theta;
    if (o->n_layers == 0u || o->n_layers > KONT_QWEN4_MAX_LAYERS || layer_is_qsa_len < o->n_layers) return 0;
    for (uint32_t l = 0u; l < o->n_layers; ++l) {
        if (layer_is_qsa[l] > 1u) return 0;
        o->layer_is_qsa[l] = layer_is_qsa[l];
    }
    return q4_valid_cfg(o) ? 1 : 0;
}

/* =========================================================================
 * 2. Portable Page-Aligned Allocator & Zero-Copy Quantized Matvec
 * ========================================================================= */

void *kont_qwen4_alloc_page_aligned(size_t min_bytes, size_t *out_alloc_bytes) {
    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    size_t raw = min_bytes ? min_bytes : psz;
    if (raw > SIZE_MAX - (psz - 1u)) return NULL;
    size_t aligned = (raw + psz - 1u) & ~(psz - 1u);
    void *ptr = NULL;
    if (posix_memalign(&ptr, psz, aligned) != 0 || !ptr) return NULL;
    memset(ptr, 0, aligned);
    if (out_alloc_bytes) *out_alloc_bytes = aligned;
    return ptr;
}

void kont_qwen4_quant_dequant_row(const kont_qwen4_quant_mat_t *qmat,
                                  uint32_t row, float *dst, uint32_t K) {
    if (!dst || K == 0u) return;
    if (!qmat || !qmat->data || qmat->cols != K || row >= qmat->rows) {
        memset(dst, 0, (size_t)K * sizeof(float));
        return;
    }
    if (qmat->dtype == (uint32_t)KONT_DTYPE_Q4_0) {
        if ((K & 31u) != 0u) { memset(dst, 0, (size_t)K * sizeof(float)); return; }
        const uint32_t nb = K >> 5u;
        const size_t row_bytes = (size_t)nb * 18u;
        if ((size_t)(row + 1u) * row_bytes > qmat->byte_len) {
            memset(dst, 0, (size_t)K * sizeof(float));
            return;
        }
        const uint8_t *rp = (const uint8_t *)qmat->data + (size_t)row * row_bytes;
        for (uint32_t b = 0u; b < nb; ++b) {
            const uint8_t *blk = rp + (size_t)b * 18u;
            uint16_t d16 = 0u;
            memcpy(&d16, blk, 2u);
            const float d = kont_f16_to_f32(d16);
            float *y = dst + (size_t)b * 32u;
            for (uint32_t i = 0u; i < 16u; ++i) {
                y[i]       = (float)((int)(blk[2u + i] & 0xFu) - 8) * d;
                y[i + 16u] = (float)((int)(blk[2u + i] >> 4u)  - 8) * d;
            }
        }
        return;
    }
    kont_weight_tensor_t wt;
    memset(&wt, 0, sizeof(wt));
    wt.data     = qmat->data;
    wt.byte_len = qmat->byte_len;
    wt.rows     = qmat->rows;
    wt.cols     = qmat->cols;
    wt.dtype    = (kont_dtype_t)qmat->dtype;
    wt.owned    = 0u;
    kont_cpu_dequant_wt_row(&wt, row, dst, K);
}

void kont_qwen4_quant_matvec_slice(const kont_qwen4_quant_mat_t *qmat,
                                   uint32_t row_off, const float *x,
                                   float *out, uint32_t N, uint32_t K) {
    if (!out || N == 0u) return;
    if (!qmat || !qmat->data || !x || K == 0u || qmat->cols != K ||
        row_off > qmat->rows || N > qmat->rows - row_off) {
        memset(out, 0, (size_t)N * sizeof(float));
        return;
    }
    if (qmat->dtype == (uint32_t)KONT_DTYPE_Q4_0) {
        if ((K & 31u) != 0u) { memset(out, 0, (size_t)N * sizeof(float)); return; }
        const uint32_t nb = K >> 5u;
        const size_t row_bytes = (size_t)nb * 18u;
        if ((size_t)(row_off + N) * row_bytes > qmat->byte_len) {
            memset(out, 0, (size_t)N * sizeof(float));
            return;
        }
        const uint8_t *base = (const uint8_t *)qmat->data;
        for (uint32_t n = 0u; n < N; ++n) {
            const uint8_t *rp = base + (size_t)(row_off + n) * row_bytes;
            float sum = 0.0f;
            for (uint32_t b = 0u; b < nb; ++b) {
                const uint8_t *blk = rp + (size_t)b * 18u;
                uint16_t d16 = 0u;
                memcpy(&d16, blk, 2u);
                const float d = kont_f16_to_f32(d16);
                const float *xb = x + (size_t)b * 32u;
                for (uint32_t i = 0u; i < 16u; ++i)
                    sum += ((float)((int)(blk[2u + i] & 0xFu) - 8) * d) * xb[i];
                for (uint32_t i = 0u; i < 16u; ++i)
                    sum += ((float)((int)(blk[2u + i] >> 4u)  - 8) * d) * xb[i + 16u];
            }
            out[n] = sum;
        }
        return;
    }
    kont_weight_tensor_t wt;
    memset(&wt, 0, sizeof(wt));
    wt.data     = qmat->data;
    wt.byte_len = qmat->byte_len;
    wt.rows     = qmat->rows;
    wt.cols     = qmat->cols;
    wt.dtype    = (kont_dtype_t)qmat->dtype;
    wt.owned    = 0u;
    kont_cpu_gemm_nt_weight_slice(out, x, NULL, &wt, row_off, 1u, N, K);
}

/* =========================================================================
 * 3. Direct Main-Engine `kont_engine_submit` CPU Batch Execution
 * ========================================================================= */

int32_t kont_qwen4_batch_exec_cpu(const kont_model_t *m, kont_batch_ctx_t *bc,
                                  int32_t deterministic_gemm, int32_t compute_logits) {
    (void)deterministic_gemm;
    if (!m || !m->qwen4_model || !bc || bc->cur_batch == 0u) return 0;
    const kont_qwen4_config_t *cfg = kont_qwen4_model_config(m->qwen4_model);
    if (!cfg || cfg->hidden_dim != m->hidden_dim || cfg->vocab_size != m->vocab_size) return 0;
    if (!kont_batch_ctx_ensure_cpu_scratch(bc, m, compute_logits != 0)) return 0;

    const uint32_t B = bc->cur_batch;
    const uint32_t H = cfg->hidden_dim;
    const uint32_t V = cfg->vocab_size;
    const uint32_t max_len = bc->max_seq_len ? bc->max_seq_len : 2048u;

    for (uint32_t b = 0u; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        const int32_t tid = bc->in_tokens[b];
        const uint32_t pos = bc->positions[b];
        if (!seq || tid < 0 || (uint32_t)tid >= V || pos >= max_len) return 0;
        if (seq->arena && m->tokens_per_block > 0u) {
            const uint32_t blk_idx = pos / m->tokens_per_block;
            if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        }
        if (!seq->qwen4_sess) {
            seq->qwen4_sess = kont_qwen4_session_create(m->qwen4_model, max_len);
            if (!seq->qwen4_sess) return 0;
        }
        if (pos < kont_qwen4_session_pos(seq->qwen4_sess)) {
            if (!kont_qwen4_session_rewind_pos(seq->qwen4_sess, pos)) return 0;
        }
        const int want_row_logits = (compute_logits == 2)
            ? ((bc->want_logits && bc->want_logits[b]) ? 1 : 0)
            : (compute_logits != 0);
        float *row_hid = bc->X + (size_t)b * H;
        float *row_logits = want_row_logits ? (bc->logits + (size_t)b * V) : NULL;
        const int32_t raw_tok = kont_qwen4_forward_step_plan_f32(m->qwen4_model, seq->qwen4_sess,
                                                                 tid, NULL, bc->active_plan_bytecode,
                                                                 row_hid, row_logits);
        if (raw_tok < 0) return 0;
        if (want_row_logits) {
            bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], row_logits, V);
        } else {
            bc->out_tokens[b] = (compute_logits == 2) ? -1 : 0;
        }
    }
    return (int32_t)B;
}

/* =========================================================================
 * 4. Built-In End-to-End 0-ULP Self-Verifier
 * ========================================================================= */
