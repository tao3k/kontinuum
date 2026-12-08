/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Blind Format Bridge, Dual-Format Active Weight Binding Table (WBT)
 * Name Resolver, Main-Engine Wrapper, MTP Proposer & On-Disk Binary-Patched
 * Alien Zero-C-Edit 0-ULP Onboarding Self-Verifier.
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
#include "kont_qwen4_loader.h"
#include "kont_weight_binding.h"

#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define PRIM_BR_MAX_CFG_BYTES (16u * 1024u * 1024u)
#define PRIM_BR_PLE_HOT_CAP   (256ULL * 1024ULL * 1024ULL)

/* ---- 1. Shared Dual-Format Active WBT Name Resolver ---- */

int kont_prim_resolve_wbt_name(const char *canonical_name, int is_st, uint32_t attempt_k,
                               char *out_name, size_t cap, int *out_role_has_wbt) {
    if (out_role_has_wbt) *out_role_has_wbt = 0;
    if (!canonical_name || !out_name || !cap || kont_weight_binding_active_generation() == 0u) return 0;
    static const struct { const char *k; uint16_t r; } kg[] = {
        {"model.embed_tokens.weight", KONT_WROLE_TOK_EMBED}, {"embed_tokens.weight", KONT_WROLE_TOK_EMBED},
        {"lm_head.weight", KONT_WROLE_LM_HEAD},
        {"model.hyper_connection_mixer.hc_norm.weight", KONT_WROLE_HC_FINAL_NORM},
        {"final_hc.hc_norm.weight", KONT_WROLE_HC_FINAL_NORM}, {"final_hc.norm.weight", KONT_WROLE_HC_FINAL_NORM},
        {"model.hyper_connection_mixer.w_down.weight", KONT_WROLE_HC_FINAL_DOWN},
        {"final_hc.w_down.weight", KONT_WROLE_HC_FINAL_DOWN}, {"final_hc.down.weight", KONT_WROLE_HC_FINAL_DOWN},
        {"model.hyper_connection_mixer.w_up.weight", KONT_WROLE_HC_FINAL_UP},
        {"final_hc.w_up.weight", KONT_WROLE_HC_FINAL_UP}, {"final_hc.up.weight", KONT_WROLE_HC_FINAL_UP},
        {"mtp.fc.weight", KONT_WROLE_MTP_FC},
        {"mtp.norm_emb.weight", KONT_WROLE_MTP_NORM_EMB}, {"mtp.pre_fc_norm_embedding.weight", KONT_WROLE_MTP_NORM_EMB},
        {"mtp.norm_hid.weight", KONT_WROLE_MTP_NORM_HID}, {"mtp.pre_fc_norm_hidden.weight", KONT_WROLE_MTP_NORM_HID}
    };
    enum { PM_ALL = KONT_WLMASK_GQA | KONT_WLMASK_SSM | KONT_WLMASK_MOE, PM_PLE = PM_ALL | KONT_WLMASK_GLOBAL };
    static const struct { const char *k; uint16_t r; uint32_t m; } kl[] = {
        {"ple.table.weight", KONT_WROLE_PLE_TABLE, PM_PLE}, {"ple.proj.weight", KONT_WROLE_PLE_PROJ, PM_PLE},
        {"hc_attn_norm.weight", KONT_WROLE_HC_ATTN_NORM, PM_ALL}, {"attn_hc.norm.weight", KONT_WROLE_HC_ATTN_NORM, PM_ALL},
        {"attn_hc.hc_norm.weight", KONT_WROLE_HC_ATTN_NORM, PM_ALL},
        {"hc_attn_down.weight", KONT_WROLE_HC_ATTN_DOWN, PM_ALL}, {"attn_hc.down.weight", KONT_WROLE_HC_ATTN_DOWN, PM_ALL},
        {"hc_attn_up.weight", KONT_WROLE_HC_ATTN_UP, PM_ALL}, {"attn_hc.up.weight", KONT_WROLE_HC_ATTN_UP, PM_ALL},
        {"hc_attn_inject.weight", KONT_WROLE_HC_ATTN_INJECT, PM_ALL}, {"attn_hc.inject.weight", KONT_WROLE_HC_ATTN_INJECT, PM_ALL},
        {"hc_moe_norm.weight", KONT_WROLE_HC_MLP_NORM, PM_ALL}, {"mlp_hc.norm.weight", KONT_WROLE_HC_MLP_NORM, PM_ALL},
        {"mlp_hc.hc_norm.weight", KONT_WROLE_HC_MLP_NORM, PM_ALL},
        {"hc_moe_down.weight", KONT_WROLE_HC_MLP_DOWN, PM_ALL}, {"mlp_hc.down.weight", KONT_WROLE_HC_MLP_DOWN, PM_ALL},
        {"hc_moe_up.weight", KONT_WROLE_HC_MLP_UP, PM_ALL}, {"mlp_hc.up.weight", KONT_WROLE_HC_MLP_UP, PM_ALL},
        {"hc_moe_inject.weight", KONT_WROLE_HC_MLP_INJECT, PM_ALL}, {"mlp_hc.inject.weight", KONT_WROLE_HC_MLP_INJECT, PM_ALL},
        {"self_attn.q_proj.weight", KONT_WROLE_ATTN_Q, KONT_WLMASK_GQA}, {"self_attn.k_proj.weight", KONT_WROLE_ATTN_K, KONT_WLMASK_GQA},
        {"self_attn.v_proj.weight", KONT_WROLE_ATTN_V, KONT_WLMASK_GQA}, {"self_attn.o_proj.weight", KONT_WROLE_ATTN_O, KONT_WLMASK_GQA},
        {"self_attn.q_norm.weight", KONT_WROLE_ATTN_Q_NORM, KONT_WLMASK_GQA}, {"self_attn.k_norm.weight", KONT_WROLE_ATTN_K_NORM, KONT_WLMASK_GQA},
        {"self_attn.index_qk_proj.weight", KONT_WROLE_QSA_INDEX_QK, KONT_WLMASK_GQA},
        {"self_attn.index_q_ln.weight", KONT_WROLE_QSA_INDEX_Q_LN, KONT_WLMASK_GQA},
        {"self_attn.index_k_ln.weight", KONT_WROLE_QSA_INDEX_K_LN, KONT_WLMASK_GQA},
        {"linear_attn.qkv_proj.weight", KONT_WROLE_SSM_QKV, KONT_WLMASK_SSM}, {"linear_attn.in_proj_qkv.weight", KONT_WROLE_SSM_QKV, KONT_WLMASK_SSM},
        {"linear_attn.z_proj.weight", KONT_WROLE_SSM_Z, KONT_WLMASK_SSM}, {"linear_attn.in_proj_z.weight", KONT_WROLE_SSM_Z, KONT_WLMASK_SSM},
        {"linear_attn.a_proj.weight", KONT_WROLE_SSM_A, KONT_WLMASK_SSM}, {"linear_attn.in_proj_a.weight", KONT_WROLE_SSM_A, KONT_WLMASK_SSM},
        {"linear_attn.b_proj.weight", KONT_WROLE_SSM_B, KONT_WLMASK_SSM}, {"linear_attn.in_proj_b.weight", KONT_WROLE_SSM_B, KONT_WLMASK_SSM},
        {"linear_attn.o_proj.weight", KONT_WROLE_SSM_OUT, KONT_WLMASK_SSM}, {"linear_attn.out_proj.weight", KONT_WROLE_SSM_OUT, KONT_WLMASK_SSM},
        {"linear_attn.conv1d.weight", KONT_WROLE_SSM_CONV1D, KONT_WLMASK_SSM}, {"linear_attn.A_log", KONT_WROLE_SSM_A_BIAS, KONT_WLMASK_SSM},
        {"linear_attn.dt_bias", KONT_WROLE_SSM_A_SCALE, KONT_WLMASK_SSM}, {"linear_attn.norm.weight", KONT_WROLE_SSM_NORM, KONT_WLMASK_SSM},
        {"mlp.router.weight", KONT_WROLE_MOE_ROUTER, PM_ALL}, {"mlp.gate.weight", KONT_WROLE_MOE_ROUTER, PM_ALL},
        {"mlp.experts.gate_proj.weight", KONT_WROLE_MOE_GATE, PM_ALL}, {"mlp.experts.up_proj.weight", KONT_WROLE_MOE_UP, PM_ALL},
        {"mlp.experts.down_proj.weight", KONT_WROLE_MOE_DOWN, PM_ALL},
        {"mlp.shared_expert.gate_proj.weight", KONT_WROLE_MOE_SH_GATE, PM_ALL},
        {"mlp.shared_expert.up_proj.weight", KONT_WROLE_MOE_SH_UP, PM_ALL},
        {"mlp.shared_expert.down_proj.weight", KONT_WROLE_MOE_SH_DOWN, PM_ALL},
        {"mlp.shared_expert_gate.weight", KONT_WROLE_MOE_SH_GATE_SC, PM_ALL}
    };
    uint16_t role = 0u; uint32_t lidx = 0u, lmask = 0u; int mapped = 0;
    const char *p = (strncmp(canonical_name, "model.layers.", 13u) == 0) ? (canonical_name + 13u)
                  : ((strncmp(canonical_name, "layers.", 7u) == 0) ? (canonical_name + 7u) : NULL);
    if (p && isdigit((unsigned char)*p)) {
        while (isdigit((unsigned char)*p)) { lidx = lidx * 10u + (uint32_t)(*p - '0'); ++p; }
        if (*p++ == '.') {
            for (size_t i = 0u; i < sizeof(kl) / sizeof(kl[0]); ++i) {
                if (strcmp(p, kl[i].k) == 0) { role = kl[i].r; lmask = kl[i].m; mapped = 1; break; }
            }
        }
    } else {
        for (size_t i = 0u; i < sizeof(kg) / sizeof(kg[0]); ++i) {
            if (strcmp(canonical_name, kg[i].k) == 0) { role = kg[i].r; lmask = KONT_WLMASK_GLOBAL; mapped = 1; break; }
        }
    }
    if (!mapped) return 0;
    const kont_weight_binding_table_t *tbl = kont_weight_binding_active_get();
    if (out_role_has_wbt && kont_weight_binding_nth_match(tbl, role, lmask, is_st, 0u) != NULL)
        *out_role_has_wbt = 1;
    const kont_weight_binding_entry_t *e = kont_weight_binding_nth_match(tbl, role, lmask, is_st, attempt_k);
    if (!e) return 0;
    const char *pat = is_st ? e->st_pat : e->gguf_pat;
    return (pat && pat[0] && kont_weight_binding_format2(pat, lidx, 0u, out_name, cap)) ? 1 : 0;
}

/* ---- 2. Bounded JSON Config Probe & Main-Engine Wrapper ---- */

static int br_join(char *out, size_t cap, const char *dir, const char *file) {
    if (!out || !dir || !file || !dir[0] || !file[0]) return 0;
    const size_t dl = strlen(dir);
    const int n = snprintf(out, cap, (dir[dl - 1u] == '/') ? "%s%s" : "%s/%s", dir, file);
    return (n > 0 && (size_t)n < cap) ? 1 : 0;
}
static const char *br_ws(const char *p, const char *e) { while (p < e && isspace((unsigned char)*p)) ++p; return p; }
static const char *br_str(const char *p, const char *e) {
    if (p >= e || *p != '"') return NULL;
    for (++p; p < e; ++p) { if (*p == '\\') { if (++p >= e) return NULL; } else if (*p == '"') return p + 1; }
    return NULL;
}
static const char *br_skip(const char *p, const char *e) {
    p = br_ws(p, e); if (p >= e) return NULL;
    if (*p == '"') return br_str(p, e);
    if (*p == '{' || *p == '[') {
        const char o = *p, cl = (*p == '{') ? '}' : ']';
        for (int d = 0; p < e; ++p) {
            if (*p == '"') { if (!(p = br_str(p, e))) return NULL; --p; }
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
    if (!br_join(cfg_path, sizeof(cfg_path), path, "config.json")) return 0;
    const int fd = open(cfg_path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 ||
        (uint64_t)st.st_size > (uint64_t)PRIM_BR_MAX_CFG_BYTES) { close(fd); return 0; }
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
    const char *e = buf + sz, *p = br_ws(buf, e);
    if (p < e && *p == '{') {
        for (p = br_ws(p + 1, e); p < e && *p != '}'; p = br_ws(p, e)) {
            const char *ks = p + 1, *ke = br_str(p, e); if (!ke) break;
            p = br_ws(ke, e); if (p >= e || *p != ':') break;
            const char *v0 = br_ws(p + 1, e), *v1 = br_skip(v0, e); if (!v1) break;
            if ((size_t)(ke - 1 - ks) == 10u && memcmp(ks, "model_type", 10u) == 0) {
                match = ((size_t)(v1 - v0) == 11u && v0[0] == '"' && v1[-1] == '"' && !memcmp(v0 + 1, "qwen4_moe", 9u));
                break;
            }
            p = br_ws(v1, e); if (p < e && *p == ',') ++p;
        }
    }
    free(buf); return match;
}

kont_qwen4_model_t *kont_model_qwen4_handle(const kont_model_t *model) { return model ? model->qwen4_model : NULL; }

kont_model_t *kont_qwen4_wrap_kont_model(kont_qwen4_model_t *qm, kont_dtype_t weight_dtype,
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
    kont_qwen4_model_t *qm = kont_qwen4_model_load_safetensors_dir(path, PRIM_BR_PLE_HOT_CAP);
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
