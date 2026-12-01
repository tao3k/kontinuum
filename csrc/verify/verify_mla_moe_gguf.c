/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0020 Zero-Copy Quantized GGUF MLA / DSA Sparse-MLA & Sparse MoE
 * Conformance Oracle and Live HTTP/SSE E2E Fixture Emitter.
 *
 * Verifies GGUF v3 write -> zero-copy POSIX mmap reload -> 0-ULP B=1 == B=8
 * batch invariance, non-zero logit guard & CPU == target backend parity across:
 *   - All 8 weight dtypes: F32, F16, BF16, FP8_E4M3, Q8_0, Q4_0, Q4_K_M, Q6_K
 *   - Orthogonal topologies:
 *       (1) DSA Sparse-MLA (`sparse_topk_blocks=3`) + Sigmoid+Bias Sparse MoE + Q8_0 KV
 *       (2) GQA + QK-Norm + Sigmoid+Bias Sparse MoE + Q8_0 KV
 */

#include "kont_internal.h"

#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define KONT_MOE_FIXTURE_VOCAB 320u
#define KONT_MOE_FIXTURE_SPECIAL_BASE 312u

static uint32_t moe_encode_utf8(uint32_t cp, char out[5]) {
    if (cp < 0x80u) {
        out[0] = (char)cp; out[1] = '\0'; return 1u;
    } else if (cp < 0x800u) {
        out[0] = (char)(0xC0u | (cp >> 6));
        out[1] = (char)(0x80u | (cp & 0x3Fu));
        out[2] = '\0';
        return 2u;
    } else {
        out[0] = (char)(0xE0u | (cp >> 12));
        out[1] = (char)(0x80u | ((cp >> 6) & 0x3Fu));
        out[2] = (char)(0x80u | (cp & 0x3Fu));
        out[3] = '\0';
        return 3u;
    }
}

static void build_moe_fixture_vocab(char tok_buf[KONT_MOE_FIXTURE_VOCAB][32],
                                    const char *tok_ptrs[KONT_MOE_FIXTURE_VOCAB],
                                    int32_t tok_types[KONT_MOE_FIXTURE_VOCAB],
                                    int32_t *eos_out) {
    int is_direct[256];
    memset(is_direct, 0, sizeof(is_direct));
    for (int b = 33; b <= 126; ++b) is_direct[b] = 1;
    for (int b = 161; b <= 172; ++b) is_direct[b] = 1;
    for (int b = 174; b <= 255; ++b) is_direct[b] = 1;

    uint32_t extra = 256u;
    for (uint32_t b = 0u; b < 256u; ++b) {
        uint32_t cp = is_direct[b] ? b : extra++;
        moe_encode_utf8(cp, tok_buf[b]);
        tok_ptrs[b] = tok_buf[b];
        tok_types[b] = 1;
    }

    static const char *const words[] = {
        "true", "false", "null", "status", "ok", "answer", "hello", "world",
        "json", "result", "value", "code", "done", "sparse", "latent", "expert"
    };
    const uint32_t nw = (uint32_t)(sizeof(words) / sizeof(words[0]));
    for (uint32_t i = 0u; i < (KONT_MOE_FIXTURE_SPECIAL_BASE - 256u); ++i) {
        uint32_t id = 256u + i;
        if (i < nw) snprintf(tok_buf[id], sizeof(tok_buf[id]), "%s", words[i]);
        else        snprintf(tok_buf[id], sizeof(tok_buf[id]), "tok%u", i);
        tok_ptrs[id] = tok_buf[id];
        tok_types[id] = 1;
    }

    static const char *const specials[8] = {
        "<|endoftext|>", "<|im_start|>", "<|im_end|>", "<tool_call>",
        "</tool_call>", "<think>", "</think>", "<|object_ref_end|>"
    };
    for (uint32_t i = 0u; i < 8u; ++i) {
        uint32_t id = KONT_MOE_FIXTURE_SPECIAL_BASE + i;
        snprintf(tok_buf[id], sizeof(tok_buf[id]), "%s", specials[i]);
        tok_ptrs[id] = tok_buf[id];
        tok_types[id] = 3;
    }
    *eos_out = (int32_t)(KONT_MOE_FIXTURE_SPECIAL_BASE + 2u);
}

static void wr_json_str(FILE *fp, const char *s) {
    fputc('"', fp);
    for (const unsigned char *p = (const unsigned char *)s; *p; ++p) {
        if (*p == '"' || *p == '\\') fputc('\\', fp);
        fputc((int)*p, fp);
    }
    fputc('"', fp);
}

static int write_moe_tokenizer_json(const char *path,
                                    const char *const tok_ptrs[KONT_MOE_FIXTURE_VOCAB]) {
    FILE *fp = fopen(path, "wb");
    if (!fp) return 0;
    fprintf(fp, "{\"version\":\"1.0\",\"added_tokens\":[");
    for (uint32_t i = 0u; i < 8u; ++i) {
        uint32_t id = KONT_MOE_FIXTURE_SPECIAL_BASE + i;
        if (i > 0u) fputc(',', fp);
        fprintf(fp, "{\"id\":%u,\"content\":", id);
        wr_json_str(fp, tok_ptrs[id]);
        fprintf(fp, ",\"special\":true}");
    }
    fprintf(fp, "],\"model\":{\"type\":\"BPE\",\"vocab\":{");
    for (uint32_t i = 0u; i < KONT_MOE_FIXTURE_VOCAB; ++i) {
        if (i > 0u) fputc(',', fp);
        wr_json_str(fp, tok_ptrs[i]);
        fprintf(fp, ":%u", i);
    }
    fprintf(fp, "},\"merges\":[]}}\n");
    fclose(fp);
    return 1;
}

static int verify_gguf_model_0ulp_and_cpu_parity(const char *backend_name,
                                                 const kont_model_t *m_gguf,
                                                 uint32_t prefix_len,
                                                 uint32_t max_seq,
                                                 uint32_t salt) {
    const uint32_t vocab = m_gguf->vocab_size;
    const uint32_t tpb   = m_gguf->tokens_per_block;
    const uint32_t bpb   = kont_model_kv_block_bytes(m_gguf);
    const uint32_t B_par = 8u;
    const uint32_t max_blks = (max_seq + tpb - 1u) / tpb;
    const uint32_t suffix_len = 3u;
    const uint32_t total_len = prefix_len + suffix_len;

    kont_arena_t *arena = kont_arena_create(128u, bpb);
    kont_engine_t *eng  = arena ? kont_engine_create(backend_name, m_gguf, arena, B_par, max_seq) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m_gguf, B_par, max_seq);
    float *ref_logits = (float *)calloc(vocab, sizeof(float));
    uint32_t *prompt  = (uint32_t *)calloc(total_len, sizeof(uint32_t));
    if (!arena || !eng || !bc || !ref_logits || !prompt) {
        free(prompt); free(ref_logits);
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        if (arena) kont_arena_destroy(arena);
        return 0;
    }

    for (uint32_t i = 0u; i < total_len; ++i) prompt[i] = (i * 13u + 7u + salt) % vocab;

    int ok = 1;
    kont_seq_t *root = kont_seq_create(arena, max_blks);
    if (!root) ok = 0;
    for (uint32_t p = 0u; ok && p < prefix_len; ++p) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, root, p, (int32_t)prompt[p], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, 0) != 1) ok = 0;
    }

    /* Serial B=1 reference on COW fork */
    kont_seq_t *s_ref = ok ? kont_seq_fork(root) : NULL;
    int32_t ref_tok = -1;
    if (!s_ref) ok = 0;
    for (uint32_t s = 0u; ok && s < suffix_len; ++s) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, s_ref, prefix_len + s, (int32_t)prompt[prefix_len + s], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, (s + 1u == suffix_len) ? 1 : 0) != 1) {
            ok = 0; break;
        }
        if (s + 1u == suffix_len) {
            ref_tok = kont_batch_result_token(bc, 0u);
            const float *lp = kont_engine_batch_logits_ptr(eng, 0u);
            if (!lp) ok = 0;
            else memcpy(ref_logits, lp, (size_t)vocab * sizeof(float));
        }
    }

    /* Parallel B=8 batch invariance (memcmp == 0 on row 0) */
    kont_seq_t *forks[8] = {0};
    for (uint32_t b = 0u; ok && b < B_par; ++b) {
        forks[b] = kont_seq_fork(root);
        if (!forks[b]) ok = 0;
    }
    for (uint32_t s = 0u; ok && s < suffix_len; ++s) {
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B_par; ++b) {
            int32_t tok = (b == 0u) ? (int32_t)prompt[prefix_len + s]
                                    : (int32_t)((prompt[prefix_len + s] + b * 5u) % vocab);
            if (kont_batch_push(bc, forks[b], prefix_len + s, tok, NULL) < 0) { ok = 0; break; }
        }
        if (!ok || kont_engine_batch_exec(eng, bc, 1, (s + 1u == suffix_len) ? 1 : 0) != (int32_t)B_par) {
            ok = 0; break;
        }
    }
    if (ok) {
        const float *lp0 = kont_engine_batch_logits_ptr(eng, 0u);
        float max_abs = 0.0f;
        if (lp0) {
            for (uint32_t v = 0u; v < vocab; ++v) {
                float a = fabsf(lp0[v]);
                if (isnan(lp0[v]) || isinf(lp0[v])) { ok = 0; break; }
                if (a > max_abs) max_abs = a;
            }
        }
        /* Guard against silent-zero dequant fallthrough (ADR-0022, Lean Theorem 106). */
        if (!lp0 || max_abs <= 1e-4f ||
            kont_batch_result_token(bc, 0u) != ref_tok ||
            memcmp(lp0, ref_logits, (size_t)vocab * sizeof(float)) != 0) {
            ok = 0;
        }
    }

    /* Cross-backend CPU argmax & logit parity when verifying an accelerator (e.g. Metal) */
    if (ok && strcmp(backend_name, "cpu") != 0) {
        kont_engine_t *cpu_eng = kont_engine_create("cpu", m_gguf, arena, 1u, max_seq);
        kont_seq_t *cseq = cpu_eng ? kont_seq_create(arena, max_blks) : NULL;
        if (!cpu_eng || !cseq) {
            ok = 0;
        } else {
            for (uint32_t t = 0u; ok && t < total_len; ++t) {
                kont_batch_reset(bc);
                if (kont_batch_push(bc, cseq, t, (int32_t)prompt[t], NULL) < 0 ||
                    kont_engine_batch_exec(cpu_eng, bc, 1, (t + 1u == total_len) ? 1 : 0) != 1) {
                    ok = 0; break;
                }
            }
            const float *clp = ok ? kont_engine_batch_logits_ptr(cpu_eng, 0u) : NULL;
            if (ok) {
                if (!clp || kont_batch_result_token(bc, 0u) != ref_tok) {
                    ok = 0;
                } else {
                    for (uint32_t v = 0u; v < vocab; ++v) {
                        if (fabsf(clp[v] - ref_logits[v]) > 5e-3f) { ok = 0; break; }
                    }
                }
            }
        }
        if (cseq) (void)kont_seq_release_all(cseq);
        if (cpu_eng) kont_engine_destroy(cpu_eng);
    }

    for (uint32_t b = 0u; b < B_par; ++b) if (forks[b]) (void)kont_seq_release_all(forks[b]);
    if (s_ref) (void)kont_seq_release_all(s_ref);
    if (root)  (void)kont_seq_release_all(root);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    if (kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_arena_destroy(arena);
    free(prompt);
    free(ref_logits);
    return ok;
}

static int verify_one_gguf_roundtrip(const char *backend_name, int is_mla,
                                     int32_t target_dtype, uint32_t salt) {
    /* K-quants (Q4_K_M, Q6_K) require 256-aligned K across every weight matrix;
     * all other dtypes use 32-aligned dims (Lean Theorem 106). */
    const int is_kquant = (target_dtype == (int32_t)KONT_DTYPE_Q4_K_M ||
                           target_dtype == (int32_t)KONT_DTYPE_Q6_K);
    const uint32_t H     = is_kquant ? 256u : 128u;
    const uint32_t r_kv  = is_kquant ? 256u : 64u;
    const uint32_t d_np  = is_kquant ? 64u  : 32u;
    const uint32_t d_rp  = 32u;
    const uint32_t F_exp = is_kquant ? 256u : 96u;
    const uint32_t F_sh  = is_kquant ? 256u : 64u;
    const uint32_t V     = is_kquant ? 256u : 128u;
    const uint32_t exp_L = r_kv + d_rp;

    kont_model_t *m_src = is_mla
        ? kont_model_create_mla_moe(2u, H, 4u, r_kv, d_np, d_rp, 8u, 2u, F_exp, F_sh, V, 8u, 5500ULL + salt)
        : kont_model_create_gqa_moe(2u, H, 4u, 2u, 1u, 8u, 2u, F_exp, F_sh, V, 8u, 6600ULL + salt);
    if (!m_src) return 0;
    if (kont_model_set_moe_routing_kind(m_src, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0 ||
        (is_mla && kont_model_set_mla_sparse_topk_blocks(m_src, 3u) != 0)) {
        kont_model_destroy(m_src);
        return 0;
    }

    char path[256];
    snprintf(path, sizeof(path), "/tmp/kont-verify-mla-moe-%ld-%d-%d-%u.gguf",
             (long)getpid(), is_mla, target_dtype, salt);
    int saved = kont_model_save_gguf(m_src, path, target_dtype);
    kont_model_destroy(m_src);
    if (!saved) { unlink(path); return 0; }

    kont_model_t *m_gguf = kont_model_load(path, "auto", "auto", 8u);
    unlink(path);
    if (!m_gguf) return 0;

    int ok = (m_gguf->mmap_base != NULL &&
              m_gguf->weight_dtype == (uint32_t)target_dtype &&
              m_gguf->n_routed_experts == 8u &&
              m_gguf->n_experts_per_tok == 2u &&
              m_gguf->moe_routing_kind == (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
    if (is_mla) {
        ok = ok && (m_gguf->state_kind == (uint32_t)KONT_STATE_MLA_LATENT &&
                    m_gguf->mla_latent_dim == exp_L &&
                    m_gguf->mla_sparse_topk_blocks == 3u &&
                    (target_dtype == (int32_t)KONT_DTYPE_Q4_0 || m_gguf->layers[0].wt_mla_q.owned == 0u));
    } else {
        ok = ok && (m_gguf->state_kind == (uint32_t)KONT_STATE_PAGED_KV &&
                    m_gguf->has_qk_norm == 1u &&
                    (target_dtype == (int32_t)KONT_DTYPE_Q4_0 || m_gguf->layers[0].wt_moe_gate.owned == 0u));
    }
    if (ok && kont_model_set_kv_dtype(m_gguf, (int32_t)KONT_DTYPE_Q8_0) != 0) ok = 0;

    /* For DSA Sparse-MLA, prefill 36 tokens (5 blocks > topk=3) to actively exercise DSA! */
    if (ok) {
        ok = verify_gguf_model_0ulp_and_cpu_parity(backend_name, m_gguf, is_mla ? 36u : 16u, 64u, salt);
    }
    kont_model_destroy(m_gguf);
    return ok;
}

int32_t kont_verify_mla_moe_gguf_0ulp(const char *backend_name) {
    if (!backend_name) return 0;
    static const int32_t dtypes[] = {
        KONT_DTYPE_F32,
        KONT_DTYPE_F16,
        KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3,
        KONT_DTYPE_Q8_0,
        KONT_DTYPE_Q4_0,
        KONT_DTYPE_Q4_K_M,
        KONT_DTYPE_Q6_K
    };
    const size_t nd = sizeof(dtypes) / sizeof(dtypes[0]);
    for (size_t i = 0u; i < nd; ++i) {
        if (!verify_one_gguf_roundtrip(backend_name, 1, dtypes[i], (uint32_t)(i * 2u + 1u))) return 0;
        if (!verify_one_gguf_roundtrip(backend_name, 0, dtypes[i], (uint32_t)(i * 2u + 2u))) return 0;
    }
    return 1;
}

int32_t kont_emit_mla_moe_e2e_fixture(const char *kind, const char *out_dir, int32_t target_dtype) {
    if (!kind || !out_dir) return 0;
    int is_mla = -1;
    if (strcmp(kind, "dsa-mla-moe") == 0)         is_mla = 1;
    else if (strcmp(kind, "gqa-qknorm-moe") == 0) is_mla = 0;
    else return 0;

    if (mkdir(out_dir, 0755) != 0 && errno != EEXIST) return 0;

    kont_model_t *m = is_mla
        ? kont_model_create_mla_moe(2u, 128u, 4u, 64u, 32u, 32u, 8u, 2u, 96u, 64u, KONT_MOE_FIXTURE_VOCAB, 16u, 202601ULL)
        : kont_model_create_gqa_moe(2u, 128u, 4u, 2u, 1u, 8u, 2u, 96u, 64u, KONT_MOE_FIXTURE_VOCAB, 16u, 202602ULL);
    if (!m) return 0;
    if (kont_model_set_moe_routing_kind(m, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0 ||
        (is_mla && kont_model_set_mla_sparse_topk_blocks(m, 3u) != 0)) {
        kont_model_destroy(m);
        return 0;
    }

    char tok_buf[KONT_MOE_FIXTURE_VOCAB][32];
    const char *tok_ptrs[KONT_MOE_FIXTURE_VOCAB];
    int32_t tok_types[KONT_MOE_FIXTURE_VOCAB];
    int32_t eos_id = -1;
    build_moe_fixture_vocab(tok_buf, tok_ptrs, tok_types, &eos_id);

    char gpath[512], tpath[512];
    snprintf(gpath, sizeof(gpath), "%s/model.gguf", out_dir);
    snprintf(tpath, sizeof(tpath), "%s/tokenizer.json", out_dir);

    int ok = kont_model_save_gguf_ex(m, gpath, target_dtype, tok_ptrs, tok_types, KONT_MOE_FIXTURE_VOCAB, eos_id)
          && write_moe_tokenizer_json(tpath, tok_ptrs);
    kont_model_destroy(m);
    return ok ? 1 : 0;
}
