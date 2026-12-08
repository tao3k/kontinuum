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
#include "kont_abi_spec_frontier.h"
#include "kont_plan_bytecode.h"
#include "kont_qwen4_engine.h"
#include "kont_qwen4_loader.h"
#include "kont_idwr_scheme_abi.h"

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

int32_t kont_qwen4_config_from_wire(const uint32_t u32_25[KONT_IDWR_QWEN4_WIRE_U32_WORDS],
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

static int verify_config_0ulp(void) {
    static const char *off = "{\"architectures\":[\"Qwen4MoeForConditionalGeneration\"],\"model_type\":\"qwen4_moe\","
        "\"vision_config\":{\"model_type\":\"qwen4_moe_vision\",\"hidden_size\":1152,\"num_hidden_layers\":27},"
        "\"text_config\":{\"model_type\":\"qwen4_moe_text\",\"vocab_size\":248320,\"hidden_size\":2048,\"num_hidden_layers\":40,"
        "\"rms_norm_eps\":1e-06,\"eos_token_id\":248044,\"full_attention_interval\":4,\"num_attention_heads\":16,"
        "\"num_key_value_heads\":2,\"head_dim\":256,\"indexer_n_heads\":4,\"indexer_head_dim\":128,\"indexer_compress_ratio\":4,"
        "\"indexer_budget\":2048,\"linear_num_key_heads\":16,\"linear_key_head_dim\":128,\"linear_num_value_heads\":32,"
        "\"linear_value_head_dim\":128,\"linear_conv_kernel_dim\":4,\"num_experts\":256,\"num_experts_per_tok\":8,"
        "\"moe_intermediate_size\":512,\"shared_expert_intermediate_size\":512,\"hc_count\":4,\"hc_lowrank\":256,"
        "\"ple_layer_ids\":[2],\"ple_embed_dim\":2048,\"rope_parameters\":{\"rope_theta\":10000000,\"partial_rotary_factor\":0.25},"
        "\"mtp_num_hidden_layers\":1,\"mtp\":{\"num_hidden_layers\":1,\"layer_types\":[\"full_attention\"]}}}";
    static const char *elt = "{\"model_type\":\"qwen4_moe\",\"num_hidden_layers\":4,\"hidden_size\":64,\"hc_count\":4,\"hc_lowrank\":16,"
        "\"num_attention_heads\":4,\"num_key_value_heads\":2,\"head_dim\":16,\"partial_rotary_factor\":0.5,\"indexer_head_dim\":16,"
        "\"linear_num_key_heads\":2,\"linear_num_value_heads\":4,\"linear_key_head_dim\":16,\"num_experts\":8,\"num_experts_per_tok\":2,"
        "\"moe_intermediate_size\":32,\"shared_expert_intermediate_size\":32,\"vocab_size\":128,"
        "\"layer_types\":[\"linear_attention\",\"linear_attention\",\"linear_attention\",\"full_attention\"]}";
    static const char *b1 = "{\"model_type\":\"qwen3_moe\",\"num_hidden_layers\":4,\"hidden_size\":64}";
    static const char *b2 = "{\"model_type\":\"qwen4_moe\",\"num_hidden_layers\":4,\"hidden_size\":64,\"hc_count\":2,\"hc_lowrank\":16,"
        "\"num_attention_heads\":4,\"num_key_value_heads\":2,\"head_dim\":16,\"linear_num_key_heads\":2,\"linear_num_value_heads\":4,"
        "\"linear_key_head_dim\":16,\"num_experts\":8,\"num_experts_per_tok\":2,\"moe_intermediate_size\":32,"
        "\"shared_expert_intermediate_size\":32,\"vocab_size\":128}";
    kont_qwen4_config_t c, c2; if (!kont_qwen4_parse_config_json(off, &c)) return 0;
    uint32_t qsa = 0u;
    for (uint32_t l = 0u; l < c.n_layers; ++l) { if (c.layer_is_qsa[l] != ((((l + 1u) % 4u) == 0u) ? 1u : 0u)) return 0; qsa += c.layer_is_qsa[l]; }
    return c.n_layers == 40u && c.hidden_dim == 2048u && c.hc_count == 4u && c.hc_lowrank == 256u && c.ple_layer_id == 1 &&
           c.ple_head_dim == 128u && c.ple_seed == 1234ULL && c.n_q_heads == 16u && c.n_kv_heads == 2u && c.head_dim == 256u &&
           c.rotary_dim == 64u && c.qsa_compress_ratio == 4u && c.qsa_idx_heads == 4u && c.qsa_idx_dim == 128u &&
           c.qsa_budget == 2048u && c.gdn_n_k_heads == 16u && c.gdn_n_v_heads == 32u && c.gdn_head_dim == 128u &&
           c.gdn_conv_kernel == 4u && c.n_routed_experts == 256u && c.n_experts_per_tok == 8u && c.moe_ffn_dim == 512u &&
           c.shared_ffn_dim == 512u && c.vocab_size == 248320u && c.eos_id == 248044LL && c.has_mtp == 1u && qsa == 10u &&
           kont_qwen4_parse_config_json(elt, &c2) && c2.layer_is_qsa[3] == 1u && c2.layer_is_qsa[0] == 0u &&
           !kont_qwen4_parse_config_json(b1, &c2) && !kont_qwen4_parse_config_json(b2, &c2);
}

int32_t kont_verify_qwen4_moe_e2e_0ulp(void) {
    if (!verify_config_0ulp()) return 0;
    kont_qwen4_config_t cfg = { 4u, 64u, 4u, 16u, 1, 8u, 1234ULL, 4u, 2u, 16u, 8u, 4u, 4u, 16u, 8u, 1u, 0u,
                                2u, 4u, 16u, 4u, 8u, 2u, 32u, 32u, 128u, 127LL, 1e-6f, 1e7f, 1u, {0, 0, 0, 1} };
    kont_qwen4_model_t *m = kont_qwen4_model_create_synthetic(&cfg, 0xA435B004ULL); if (!m) return 0;
    int ok = 1; kont_qwen4_session_t *ser[4] = {0}, *bat[4] = {0};
    for (uint32_t b = 0u; b < 4u; ++b) if (!(ser[b] = kont_qwen4_session_create(m, 32u)) || !(bat[b] = kont_qwen4_session_create(m, 32u))) ok = 0;
    float sh[4 * 64], bh[4 * 64], sl[4 * 128], bl[4 * 128]; int32_t last_tok = 0;
    for (uint32_t t = 0u; t < 12u && ok; ++t) {
        int32_t toks[4];
        for (uint32_t b = 0u; b < 4u; ++b) {
            toks[b] = (int32_t)((t * 7u + b * 19u + 3u) % 126u);
            const int32_t nt = kont_qwen4_forward_step_f32(m, ser[b], toks[b], sh + b * 64u, sl + b * 128u);
            if (nt < 0) ok = 0; else if (b == 0u) last_tok = nt;
        }
        if (!kont_qwen4_forward_batch_f32(m, bat, toks, 4u, bh, bl) || memcmp(sh, bh, sizeof(sh)) || memcmp(sl, bl, sizeof(sl))) ok = 0;
    }
    if (ok) {
        kont_qwen4_session_t *sr = kont_qwen4_session_clone(ser[0]), *sm = kont_qwen4_session_clone(ser[0]);
        kont_qwen4_session_t *sp = kont_qwen4_session_clone(ser[0]), *sb = kont_qwen4_session_clone(ser[0]);
        int32_t dm[4], rt[9], am[5], ap[5], ab[5]; float rl[9 * 128], wl[128], cl[128]; uint32_t pref = 0u;
        if (!sr || !sm || !sp || !sb || kont_qwen4_mtp_draft_with_ple_prefetch(m, sm, sh, last_tok, 4u, dm, &pref) != 4 ||
            !pref || kont_qwen4_session_pos(sm) != 12u) ok = 0;
        for (int32_t i = 0, cur = last_tok; i < 9 && ok; ++i) {
            if ((rt[i] = kont_qwen4_forward_step_f32(m, sr, cur, NULL, rl + (size_t)i * 128u)) < 0) ok = 0; else cur = rt[i];
        }
        const int32_t nm = ok ? kont_qwen4_spec_verify_wave(m, sm, last_tok, dm, 4u, am, wl) : -1;
        if (nm < 1 || nm > 5 || kont_qwen4_session_pos(sm) != 12u + (uint32_t)nm ||
            memcmp(am, rt, (size_t)nm * 4u) || memcmp(wl, rl + (size_t)(nm - 1) * 128u, 512u)) ok = 0;
        const int32_t np = ok ? kont_qwen4_spec_verify_wave(m, sp, last_tok, rt, 4u, ap, wl) : -1;
        if (np != 5 || kont_qwen4_session_pos(sp) != 17u || memcmp(ap, rt, 20u) || memcmp(wl, rl + 4u * 128u, 512u)) ok = 0;
        int32_t bd[4] = { rt[0], rt[1], (rt[2] + 1) % 128, rt[3] };
        const int32_t nb = ok ? kont_qwen4_spec_verify_wave(m, sb, last_tok, bd, 4u, ab, wl) : -1;
        if (nb != 3 || kont_qwen4_session_pos(sb) != 15u || memcmp(ab, rt, 12u) || memcmp(wl, rl + 2u * 128u, 512u)) ok = 0;
        for (int32_t i = 3, ct = ab[2]; i < 7 && ok; ++i) {
            const int32_t nt = kont_qwen4_forward_step_f32(m, sb, ct, NULL, cl);
            if (nt != rt[i] || memcmp(cl, rl + (size_t)i * 128u, 512u)) ok = 0; else ct = nt;
        }
        kont_qwen4_session_destroy(sr); kont_qwen4_session_destroy(sm);
        kont_qwen4_session_destroy(sp); kont_qwen4_session_destroy(sb);
    }
    if (ok) {
        if (kont_qwen4_session_rewind_pos(ser[0], 13u) || kont_qwen4_session_qsa_blocks(ser[0]) != 3u ||
            !kont_qwen4_session_rewind_pos(ser[0], 6u) || kont_qwen4_session_pos(ser[0]) != 6u || kont_qwen4_session_qsa_blocks(ser[0]) != 1u) ok = 0;
        kont_qwen4_config_t qcfg = cfg; qcfg.n_layers = 1u; qcfg.ple_layer_id = -1; qcfg.has_mtp = 0u; qcfg.layer_is_qsa[0] = 1u;
        kont_qwen4_model_t *qm = kont_qwen4_model_create_synthetic(&qcfg, 0xC3C80001ULL);
        kont_qwen4_session_t *qa = qm ? kont_qwen4_session_create(qm, 24u) : NULL, *qb = qm ? kont_qwen4_session_create(qm, 24u) : NULL;
        float la[128], lb[128]; if (!qm || !qa || !qb) ok = 0;
        for (uint32_t t = 0u; t < 10u && ok; ++t) if (kont_qwen4_forward_step_f32(qm, qa, (int32_t)(t + 1u), NULL, NULL) < 0) ok = 0;
        for (uint32_t t = 0u; t < 6u && ok; ++t) if (kont_qwen4_forward_step_f32(qm, qb, (int32_t)(t + 1u), NULL, NULL) < 0) ok = 0;
        if (ok && (!kont_qwen4_session_rewind_pos(qa, 6u) || kont_qwen4_session_qsa_blocks(qa) != 1u)) ok = 0;
        for (uint32_t t = 6u; t < 12u && ok; ++t)
            if (kont_qwen4_forward_step_f32(qm, qa, (int32_t)(t * 3u + 5u), NULL, la) != kont_qwen4_forward_step_f32(qm, qb, (int32_t)(t * 3u + 5u), NULL, lb) || memcmp(la, lb, sizeof(la))) ok = 0;
        kont_qwen4_session_destroy(qa); kont_qwen4_session_destroy(qb); kont_qwen4_model_destroy(qm);
    }
    for (uint32_t b = 0u; b < 4u; ++b) { kont_qwen4_session_destroy(ser[b]); kont_qwen4_session_destroy(bat[b]); }
    kont_qwen4_model_destroy(m); return ok ? 1 : 0;
}

/* =========================================================================
 * 5. Unified Cross-Backend `kont_engine_submit_ticket` Self-Verifier
 * ========================================================================= */

static int q4x_join(char *out, size_t cap, const char *dir, const char *file) {
    if (!out || !dir || !file || !dir[0] || !file[0]) return 0;
    const size_t dl = strlen(dir);
    const int n = snprintf(out, cap, (dir[dl - 1u] == '/') ? "%s%s" : "%s/%s", dir, file);
    return (n > 0 && (size_t)n < cap) ? 1 : 0;
}
static void q4x_rm(const char *dir, const char *f) { char p[1024]; if (q4x_join(p, sizeof(p), dir, f)) (void)unlink(p); }

static int q4x_submit_1(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq,
                        uint32_t pos, int32_t tok, const kont_bitset_t *mask,
                        int32_t *out_tok, float *out_logits, uint32_t V) {
    kont_batch_reset(bc);
    if (kont_batch_push(bc, seq, pos, tok, mask) < 0) return 0;
    kont_exec_ticket_t tk = kont_engine_submit_ticket(eng, bc, 1, 1);
    if (tk.slot_id < 0 || kont_engine_await_ticket(eng, tk, bc) != 1) return 0;
    const float *lp = kont_engine_batch_logits_ptr(eng, 0u);
    if (!lp) return 0;
    for (uint32_t v = 0u; v < V; ++v) if (!isfinite(lp[v])) return 0;
    if (out_tok) *out_tok = kont_batch_result_token(bc, 0u);
    if (out_logits) memcpy(out_logits, lp, (size_t)V * sizeof(float));
    return 1;
}

static void q4x_emit_plan_op(uint32_t *words, kont_plan_op_t *ops, uint32_t *nops,
                             uint16_t opcode, uint16_t layer_idx, uint32_t param0) {
    const uint32_t i = (*nops)++;
    const uint8_t sa = (uint8_t)KONT_SCRATCH_X, sb = (uint8_t)KONT_SCRATCH_NONE;
    const uint8_t dst = (uint8_t)KONT_SCRATCH_XB, fl = (uint8_t)KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;
    ops[i] = (kont_plan_op_t){ opcode, sa, sb, dst, fl, layer_idx, param0, 0u };
    words[i * 4u + 0u] = (uint32_t)opcode | ((uint32_t)sa << 16u) | ((uint32_t)sb << 24u);
    words[i * 4u + 1u] = (uint32_t)dst | ((uint32_t)fl << 8u) | ((uint32_t)layer_idx << 16u);
    words[i * 4u + 2u] = param0;
    words[i * 4u + 3u] = 0u;
}

static int q4x_verify_plan_vm_0ulp(const kont_model_t *m, kont_engine_t *eng, kont_batch_ctx_t *bc,
                                   kont_arena_t *arena, const kont_qwen4_config_t *cfg, uint32_t V) {
    static const int32_t ptoks[5] = { 5, 19, 31, 47, 73 };
    kont_seq_t *s_def = kont_seq_create(arena, 8u), *s_vm = kont_seq_create(arena, 8u);
    float *dl = (float *)malloc(5u * (size_t)V * sizeof(float)), *vl = (float *)malloc((size_t)V * sizeof(float));
    int32_t dt[5] = {0};
    int ok = (s_def && s_vm && dl && vl);
    for (uint32_t t = 0u; ok && t < 5u; ++t)
        ok = q4x_submit_1(eng, bc, s_def, t, ptoks[t], NULL, &dt[t], dl + (size_t)t * V, V);

    uint32_t words[64 * 4]; kont_plan_op_t ops[64]; uint32_t nops = 0u, covered = 0u;
    for (uint32_t l = 0u; ok && l < cfg->n_layers; ++l) {
        if ((int32_t)l == cfg->ple_layer_id)
            q4x_emit_plan_op(words, ops, &nops, (uint16_t)KONT_PLAN_OP_PLE_GATHER_PROJ, (uint16_t)l, 0u);
        if (!cfg->layer_is_qsa[l]) {
            if (l < covered) continue;
            uint32_t run = 0u;
            while (l + run < cfg->n_layers && run < 8u && !cfg->layer_is_qsa[l + run] &&
                   (run == 0u || (int32_t)(l + run) != cfg->ple_layer_id)) ++run;
            q4x_emit_plan_op(words, ops, &nops, (uint16_t)KONT_PLAN_OP_GDN_MOE_SUPER_RUN, (uint16_t)l, run);
            covered = l + run;
        } else {
            q4x_emit_plan_op(words, ops, &nops, (uint16_t)KONT_PLAN_OP_HC_PRE_MIX, (uint16_t)l, 0u);
            q4x_emit_plan_op(words, ops, &nops, (uint16_t)KONT_PLAN_OP_QSA_PREP_INDEX, (uint16_t)l, 0u);
            q4x_emit_plan_op(words, ops, &nops, (uint16_t)KONT_PLAN_OP_QSA_POST_MOE_FUSED, (uint16_t)l, 0u);
        }
        if (l + 1u == cfg->n_layers)
            q4x_emit_plan_op(words, ops, &nops, (uint16_t)KONT_PLAN_OP_HC_PRE_MIX, (uint16_t)l, 2u);
    }
    kont_plan_program_t tmp = { KONT_PLAN_MAGIC, KONT_PLAN_VERSION, nops, cfg->n_layers,
                                (uint32_t)KONT_REGIME_DECODE, 1u, 1u, 1u, 1u, 0u, 0u, 1u, 0ULL, ops };
    const uint64_t digest = kont_plan_program_digest_fnv64(&tmp);
    if (ok && (!digest || !kont_engine_install_plan_bytecode(eng, KONT_REGIME_DECODE, 1, words, nops, cfg->n_layers, 1u, 1u, digest) ||
               kont_engine_active_plan_digest(eng) != digest || kont_engine_active_plan_op_count(eng) != nops)) ok = 0;
    for (uint32_t t = 0u; ok && t < 5u; ++t) {
        int32_t vt = -1;
        ok = q4x_submit_1(eng, bc, s_vm, t, ptoks[t], NULL, &vt, vl, V) &&
             vt == dt[t] && memcmp(vl, dl + (size_t)t * V, (size_t)V * sizeof(float)) == 0;
    }
    if (ok && s_vm->qwen4_sess) {
        tmp.plan_digest_fnv64 = digest ^ 1ULL;
        if (kont_qwen4_forward_step_plan_f32(m->qwen4_model, s_vm->qwen4_sess, ptoks[0], NULL, &tmp, NULL, NULL) != -1) ok = 0;
    }
    free(vl); free(dl);
    if (s_def) kont_seq_release_all(s_def);
    if (s_vm) kont_seq_release_all(s_vm);
    return ok;
}

static int q4x_verify_model_submit(const kont_model_t *m, const kont_qwen4_config_t *cfg,
                                   const char *backend_name, int expect_quant_zero_f32) {
    if (!m || !m->qwen4_model || !cfg) return 0;
    const uint32_t V = cfg->vocab_size;
    if (expect_quant_zero_f32) {
        uint32_t qt = 0u; uint64_t qb = 0ULL, f32b = 0ULL;
        kont_qwen4_model_quant_stats(m->qwen4_model, &qt, &qb, &f32b);
        if (qt == 0u || qb == 0ULL || f32b != 0ULL) return 0;
    }

    kont_arena_t *arena = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng = arena ? kont_engine_create(backend_name, m, arena, 8u, 128u) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, 8u, 128u) : NULL;
    kont_seq_t *seq0 = bc ? kont_seq_create(arena, 8u) : NULL;
    float *la = (float *)malloc((size_t)V * sizeof(float));
    float *lb = (float *)malloc((size_t)V * sizeof(float));
    float *lc = (float *)malloc((size_t)V * sizeof(float));
    float *ser_l = (float *)malloc(4u * (size_t)V * sizeof(float));
    int ok = (arena && eng && bc && seq0 && la && lb && lc && ser_l);

    /* 1. 6-token prefill/decode sequence on seq0. */
    static const int32_t toks[6] = { 3, 17, 42, 9, 65, 11 };
    int32_t last_tok = -1;
    for (uint32_t t = 0u; ok && t < 6u; ++t) {
        ok = q4x_submit_1(eng, bc, seq0, t, toks[t], NULL, &last_tok, la, V) && (last_tok >= 0 && (uint32_t)last_tok < V);
    }
    float last_hid[64];
    const int have_hid = (ok && bc->X != NULL);
    if (have_hid) memcpy(last_hid, bc->X, sizeof(last_hid));

    /* 2. O(1) COW fork isolation, divergence, untouched-parent replay, and adopt. */
    if (ok) {
        kont_seq_t *seq_a = kont_seq_fork(seq0);
        kont_seq_t *seq_b = kont_seq_fork(seq0);
        kont_seq_t *seq_c = kont_seq_fork(seq0);
        int32_t ta = -1, tb = -1, t0 = -1, tc = -1;
        if (!seq_a || !seq_b || !seq_c) ok = 0;
        if (ok) ok = q4x_submit_1(eng, bc, seq_a, 6u, 23, NULL, &ta, la, V);
        if (ok) ok = q4x_submit_1(eng, bc, seq_b, 6u, 89, NULL, &tb, lb, V);
        if (ok && memcmp(la, lb, (size_t)V * sizeof(float)) == 0) ok = 0;
        if (ok) ok = q4x_submit_1(eng, bc, seq0, 6u, 23, NULL, &t0, lc, V);
        if (ok && (t0 != ta || memcmp(lc, la, (size_t)V * sizeof(float)) != 0)) ok = 0;
        if (ok) ok = q4x_submit_1(eng, bc, seq_c, 6u, 89, NULL, &tc, lc, V);
        if (ok && (tc != tb || memcmp(lc, lb, (size_t)V * sizeof(float)) != 0)) ok = 0;
        if (ok) {
            kont_seq_t *adopted = kont_seq_fork(seq_b);
            if (!adopted || !kont_seq_adopt(seq_a, adopted)) {
                if (adopted) kont_seq_release_all(adopted);
                ok = 0;
            }
        }
        if (seq_a) kont_seq_release_all(seq_a);
        if (seq_b) kont_seq_release_all(seq_b);
        if (seq_c) kont_seq_release_all(seq_c);
    }

    /* 3. Batched B=4 vs serial B=1 0-ULP parity across 5 steps (QSA block boundary). */
    if (ok) {
        kont_seq_t *s_ser[4] = {0}, *s_bat[4] = {0};
        for (uint32_t b = 0u; b < 4u; ++b) {
            s_ser[b] = kont_seq_create(arena, 8u);
            s_bat[b] = kont_seq_create(arena, 8u);
            if (!s_ser[b] || !s_bat[b]) ok = 0;
        }
        for (uint32_t t = 0u; ok && t < 5u; ++t) {
            int32_t bt[4], st[4];
            for (uint32_t b = 0u; ok && b < 4u; ++b) {
                bt[b] = (int32_t)((t * 7u + b * 19u + 5u) % (V - 1u));
                ok = q4x_submit_1(eng, bc, s_ser[b], t, bt[b], NULL, &st[b], ser_l + (size_t)b * V, V);
            }
            if (!ok) break;
            kont_batch_reset(bc);
            for (uint32_t b = 0u; b < 4u; ++b) if (kont_batch_push(bc, s_bat[b], t, bt[b], NULL) < 0) ok = 0;
            if (!ok) break;
            kont_exec_ticket_t tk = kont_engine_submit_ticket(eng, bc, 1, 1);
            if (tk.slot_id < 0 || kont_engine_await_ticket(eng, tk, bc) != 4) { ok = 0; break; }
            for (uint32_t b = 0u; b < 4u; ++b) {
                const float *lp = kont_engine_batch_logits_ptr(eng, b);
                if (!lp || kont_batch_result_token(bc, b) != st[b] ||
                    memcmp(lp, ser_l + (size_t)b * V, (size_t)V * sizeof(float)) != 0) { ok = 0; break; }
            }
        }
        for (uint32_t b = 0u; b < 4u; ++b) {
            if (s_ser[b]) kont_seq_release_all(s_ser[b]);
            if (s_bat[b]) kont_seq_release_all(s_bat[b]);
        }
    }

    /* 4. DFA bitset constraint mask forces argmax strictly inside allowed subset. */
    if (ok) {
        kont_seq_t *su = kont_seq_fork(seq0), *sm = kont_seq_fork(seq0);
        kont_bitset_t *bs = kont_bitset_create(V);
        int32_t utok = -1, mtok = -1;
        if (!su || !sm || !bs) ok = 0;
        if (ok) ok = q4x_submit_1(eng, bc, su, 7u, 15, NULL, &utok, la, V);
        if (ok && utok >= 0) {
            const uint32_t a0 = ((uint32_t)utok + 1u) % V;
            const uint32_t a1 = ((uint32_t)utok + 7u) % V;
            const uint32_t a2 = ((uint32_t)utok + 13u) % V;
            kont_bitset_allow(bs, a0); kont_bitset_allow(bs, a1); kont_bitset_allow(bs, a2);
            ok = q4x_submit_1(eng, bc, sm, 7u, 15, bs, &mtok, lb, V) &&
                 mtok >= 0 && mtok != utok && kont_bitset_allows(bs, mtok) == 1 &&
                 memcmp(la, lb, (size_t)V * sizeof(float)) == 0;
            if (ok) {
                uint32_t exp_best = a0;
                if (la[a1] > la[exp_best] || (la[a1] == la[exp_best] && a1 < exp_best)) exp_best = a1;
                if (la[a2] > la[exp_best] || (la[a2] == la[exp_best] && a2 < exp_best)) exp_best = a2;
                if ((uint32_t)mtok != exp_best) ok = 0;
            }
        }
        kont_bitset_destroy(bs);
        if (su) kont_seq_release_all(su);
        if (sm) kont_seq_release_all(sm);
    }

    /* 5. Native 1-layer MTP proposal alongside `kont_engine_submit_ticket`. */
    if (ok) {
        int32_t mtp_out[4] = {0}, ref_out[4] = {0}, mtp_null[4] = {0};
        uint32_t pref = 0u;
        const float *hptr = have_hid ? last_hid : NULL;
        const int32_t n_api = kont_model_mtp_propose_tokens(m, hptr, last_tok, 4u, (int32_t)cfg->eos_id, mtp_out);
        const int32_t n_ref = kont_qwen4_mtp_propose_f32(m->qwen4_model, hptr, last_tok, -1, -1, 4u, ref_out, &pref);
        if (n_ref != 4 || pref == 0u) ok = 0;
        int32_t exp_n = 0;
        for (int32_t i = 0; ok && i < n_ref; ++i) { if (ref_out[i] == (int32_t)cfg->eos_id) break; exp_n++; }
        if (ok && (n_api != exp_n || (exp_n > 0 && memcmp(mtp_out, ref_out, (size_t)exp_n * sizeof(int32_t)) != 0))) ok = 0;
        if (ok) {
            const int32_t n_null = kont_model_mtp_propose_tokens(m, NULL, last_tok, 4u, (int32_t)cfg->eos_id, mtp_null);
            if (n_null < 0 || n_null > 4) ok = 0;
            for (int32_t i = 0; ok && i < n_null; ++i) if (mtp_null[i] < 0 || (uint32_t)mtp_null[i] >= V) ok = 0;
        }
    }

    /* 6. Model-Blind Plan-VM Bytecode 0-ULP parity vs default schedule (CPU & Metal). */
    if (ok) ok = q4x_verify_plan_vm_0ulp(m, eng, bc, arena, cfg, V);

    free(ser_l); free(lc); free(lb); free(la);
    if (seq0) kont_seq_release_all(seq0);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    return ok ? 1 : 0;
}

int32_t kont_verify_qwen4_moe_engine_submit_0ulp(const char *tmp_dir, const char *backend_name) {
    if (!tmp_dir || !tmp_dir[0] || !backend_name || !backend_name[0]) return 0;
    const int created_root = (mkdir(tmp_dir, 0755) == 0);
    if (!created_root && errno != EEXIST) return 0;
    char d_st[1024], p_q4[1024], p_mx[1024];
    if (!q4x_join(d_st, sizeof(d_st), tmp_dir, "qwen4_sub_st") ||
        !q4x_join(p_q4, sizeof(p_q4), tmp_dir, "qwen4_sub_q4_0.gguf") ||
        !q4x_join(p_mx, sizeof(p_mx), tmp_dir, "qwen4_sub_mxfp4.gguf")) {
        if (created_root) (void)rmdir(tmp_dir);
        return 0;
    }

    const kont_qwen4_config_t cfg = {
        4u, 64u, 4u, 32u, 1, 16u, 1234ULL, 4u, 2u, 32u, 16u,
        4u, 4u, 32u, 8u, 1u, 0u, 2u, 4u, 32u, 4u,
        8u, 2u, 64u, 64u, 128u, 127LL, 1e-6f, 1e7f, 1u, { 0u, 0u, 0u, 1u }
    };
    const uint64_t seed = 0x401A5EEDULL;

    int ok = kont_qwen4_emit_synthetic_safetensors_dir(d_st, &cfg, seed) &&
             kont_qwen4_emit_synthetic_gguf(p_q4, &cfg, KONT_DTYPE_Q4_0, seed) &&
             kont_qwen4_emit_synthetic_gguf(p_mx, &cfg, KONT_DTYPE_MXFP4, seed);
    kont_model_t *m_st = ok ? kont_model_load(d_st, "auto", "auto", 16u) : NULL;
    kont_model_t *m_q4 = ok ? kont_model_load(p_q4, "auto", "auto", 16u) : NULL;
    kont_model_t *m_mx = ok ? kont_model_load(p_mx, "auto", "auto", 16u) : NULL;
    if (!m_st || !m_q4 || !m_mx) ok = 0;

    if (ok) ok = q4x_verify_model_submit(m_st, &cfg, backend_name, 0);
    if (ok) ok = q4x_verify_model_submit(m_q4, &cfg, backend_name, 1);
    if (ok) ok = q4x_verify_model_submit(m_mx, &cfg, backend_name, 1);

    kont_model_destroy(m_st);
    kont_model_destroy(m_q4);
    kont_model_destroy(m_mx);
    q4x_rm(d_st, "config.json");
    q4x_rm(d_st, "model.safetensors.index.json");
    q4x_rm(d_st, "model-00001-of-00002.safetensors");
    q4x_rm(d_st, "model-00002-of-00002.safetensors");
    (void)rmdir(d_st);
    (void)unlink(p_q4);
    (void)unlink(p_mx);
    if (created_root) (void)rmdir(tmp_dir);
    return ok ? 1 : 0;
}

#if !defined(KONT_ENABLE_METAL) || !defined(__APPLE__)
int32_t kont_qwen4_mtp_draft_metal_with_ple_prefetch(kont_qwen4_model_t *model, const kont_qwen4_session_t *sess,
                                                     const float *last_hidden_H, int32_t last_tok, uint32_t K,
                                                     int32_t *out_draft_toks, uint32_t *out_ple_prefetches) {
    (void)model; (void)sess; (void)last_hidden_H; (void)last_tok; (void)K; (void)out_draft_toks; (void)out_ple_prefetches;
    return -1;
}
#endif
