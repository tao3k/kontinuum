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
#include "../formats/gguf_internal.h"

#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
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

/* Verify frontier merged 3D `blk.L.attn_kv_b.weight` loads bit-identically to split
 * `attn_k_b.weight` + `attn_v_b.weight` across superblock K-quant and Q4_0 (ADR-0023). */
static int verify_merged_kv_b_bit_identical(const char *backend_name, int32_t target_dtype, uint32_t salt) {
    kont_model_t *m_src = kont_model_create_mla_moe(2u, 256u, 4u, 256u, 64u, 32u, 8u, 2u, 256u, 256u, 256u, 8u, 7700ULL + salt);
    if (!m_src) return 0;
    if (kont_model_set_moe_routing_kind(m_src, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0 ||
        kont_model_set_mla_sparse_topk_blocks(m_src, 3u) != 0) {
        kont_model_destroy(m_src);
        return 0;
    }

    char p_split[256], p_merged[256];
    snprintf(p_split,  sizeof(p_split),  "/tmp/kont-kvb-split-%ld-%d.gguf",  (long)getpid(), target_dtype);
    snprintf(p_merged, sizeof(p_merged), "/tmp/kont-kvb-merged-%ld-%d.gguf", (long)getpid(), target_dtype);
    int saved = kont_model_save_gguf(m_src, p_split, target_dtype) &&
                kont_model_save_gguf_merged_kv_b(m_src, p_merged, target_dtype);
    kont_model_destroy(m_src);
    if (!saved) { unlink(p_split); unlink(p_merged); return 0; }

    kont_model_t *m_split  = kont_model_load(p_split,  "auto", "auto", 8u);
    kont_model_t *m_merged = kont_model_load(p_merged, "auto", "auto", 8u);
    unlink(p_split);
    unlink(p_merged);
    if (!m_split || !m_merged) {
        kont_model_destroy(m_split); kont_model_destroy(m_merged);
        return 0;
    }

    int ok = (kont_model_set_kv_dtype(m_split, (int32_t)KONT_DTYPE_Q8_0) == 0 &&
              kont_model_set_kv_dtype(m_merged, (int32_t)KONT_DTYPE_Q8_0) == 0);
    if (ok) {
        kont_arena_t *a = kont_arena_create(64u, kont_model_kv_block_bytes(m_split));
        kont_engine_t *e1 = a ? kont_engine_create(backend_name, m_split, a, 1u, 64u) : NULL;
        kont_engine_t *e2 = a ? kont_engine_create(backend_name, m_merged, a, 1u, 64u) : NULL;
        kont_batch_ctx_t *bc = kont_batch_ctx_create(m_split, 1u, 64u);
        kont_seq_t *s1 = a ? kont_seq_create(a, 8u) : NULL;
        kont_seq_t *s2 = a ? kont_seq_create(a, 8u) : NULL;
        if (!a || !e1 || !e2 || !bc || !s1 || !s2) {
            ok = 0;
        } else {
            for (uint32_t p = 0u; ok && p < 20u; ++p) {
                int32_t tok = (int32_t)((p * 11u + 3u) % 256u);
                int32_t lg  = (p + 1u == 20u) ? 1 : 0;
                kont_batch_reset(bc);
                kont_batch_push(bc, s1, p, tok, NULL);
                if (kont_engine_batch_exec(e1, bc, 1, lg) != 1) { ok = 0; break; }
                kont_batch_reset(bc);
                kont_batch_push(bc, s2, p, tok, NULL);
                if (kont_engine_batch_exec(e2, bc, 1, lg) != 1) { ok = 0; break; }
            }
            if (ok) {
                const float *l1 = kont_engine_batch_logits_ptr(e1, 0u);
                const float *l2 = kont_engine_batch_logits_ptr(e2, 0u);
                if (!l1 || !l2 || memcmp(l1, l2, (size_t)m_split->vocab_size * sizeof(float)) != 0) {
                    ok = 0;
                }
            }
        }
        if (s1) (void)kont_seq_release_all(s1);
        if (s2) (void)kont_seq_release_all(s2);
        if (bc) kont_batch_ctx_destroy(bc);
        if (e1) kont_engine_destroy(e1);
        if (e2) kont_engine_destroy(e2);
        if (a) {
            if (kont_arena_live_blocks(a) != 0u) ok = 0;
            kont_arena_destroy(a);
        }
    }
    kont_model_destroy(m_split);
    kont_model_destroy(m_merged);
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
    if (!verify_merged_kv_b_bit_identical(backend_name, (int32_t)KONT_DTYPE_Q4_K_M, 101u)) return 0;
    if (!verify_merged_kv_b_bit_identical(backend_name, (int32_t)KONT_DTYPE_Q4_0,   102u)) return 0;
    return 1;
}

/* Measure wall-clock ms/decode-step for scaled frontier MLA/DSA+MoE or GQA+MoE
 * across any of the 8 native quantized GGUF dtypes on CPU or Metal (ADR-0023). */
double kont_bench_mla_moe_ms(const char *backend_name, int32_t is_mla,
                             int32_t target_dtype, uint32_t n_steps) {
    if (!backend_name || n_steps == 0u) return -1.0;
    kont_model_t *m_src = is_mla
        ? kont_model_create_mla_moe(2u, 1024u, 8u, 256u, 128u, 64u, 16u, 4u, 512u, 256u, 1024u, 16u, 9001ULL)
        : kont_model_create_gqa_moe(2u, 1024u, 8u, 2u, 1u, 16u, 4u, 512u, 256u, 1024u, 16u, 9002ULL);
    if (!m_src) return -1.0;
    if (kont_model_set_moe_routing_kind(m_src, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0 ||
        (is_mla && kont_model_set_mla_sparse_topk_blocks(m_src, 4u) != 0)) {
        kont_model_destroy(m_src);
        return -1.0;
    }

    char path[256];
    snprintf(path, sizeof(path), "/tmp/kont-bench-mla-moe-%ld-%d-%d.gguf",
             (long)getpid(), is_mla, target_dtype);
    int saved = kont_model_save_gguf(m_src, path, target_dtype);
    kont_model_destroy(m_src);
    if (!saved) { unlink(path); return -1.0; }

    kont_model_t *m = kont_model_load(path, "auto", "auto", 16u);
    unlink(path);
    if (!m || kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0) != 0) {
        kont_model_destroy(m);
        return -1.0;
    }

    const uint32_t prefill_n = 80u;
    const uint32_t max_seq = prefill_n + n_steps + 8u;
    const uint32_t max_blks = (max_seq + 15u) / 16u;
    kont_arena_t *arena = kont_arena_create(max_blks + 4u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng  = arena ? kont_engine_create(backend_name, m, arena, 1u, max_seq) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 1u, max_seq);
    kont_seq_t *seq = arena ? kont_seq_create(arena, max_blks) : NULL;
    double ms_per_step = -1.0;

    if (arena && eng && bc && seq) {
        int ok = 1;
        for (uint32_t p = 0u; ok && p < prefill_n; ++p) {
            kont_batch_reset(bc);
            kont_batch_push(bc, seq, p, (int32_t)((p * 17u + 3u) % 1024u), NULL);
            if (kont_engine_batch_exec(eng, bc, 1, 0) != 1) ok = 0;
        }
        int32_t cur_tok = 42;
        for (uint32_t w = 0u; ok && w < 2u; ++w) {
            kont_batch_reset(bc);
            kont_batch_push(bc, seq, prefill_n + w, cur_tok, NULL);
            if (kont_engine_batch_exec(eng, bc, 1, 1) != 1) { ok = 0; break; }
            cur_tok = kont_batch_result_token(bc, 0u);
        }
        if (ok) {
            struct timespec t0, t1;
            clock_gettime(CLOCK_MONOTONIC, &t0);
            for (uint32_t s = 0u; ok && s < n_steps; ++s) {
                kont_batch_reset(bc);
                kont_batch_push(bc, seq, prefill_n + 2u + s, cur_tok, NULL);
                if (kont_engine_batch_exec(eng, bc, 1, 1) != 1) { ok = 0; break; }
                cur_tok = kont_batch_result_token(bc, 0u);
            }
            clock_gettime(CLOCK_MONOTONIC, &t1);
            if (ok) {
                double elapsed_ms = ((double)(t1.tv_sec - t0.tv_sec) * 1e3) +
                                    ((double)(t1.tv_nsec - t0.tv_nsec) * 1e-6);
                ms_per_step = elapsed_ms / (double)n_steps;
            }
        }
    }

    if (seq) (void)kont_seq_release_all(seq);
    if (bc) kont_batch_ctx_destroy(bc);
    if (eng) kont_engine_destroy(eng);
    if (arena) kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ms_per_step;
}

int32_t kont_emit_mla_moe_e2e_fixture(const char *kind, const char *out_dir, int32_t target_dtype) {
    if (!kind || !out_dir) return 0;
    int is_mla = -1;
    int is_fp8_blk = 0;
    if (strcmp(kind, "dsa-mla-moe") == 0)               { is_mla = 1; }
    else if (strcmp(kind, "gqa-qknorm-moe") == 0)       { is_mla = 0; }
    else if (strcmp(kind, "dsa-mla-moe-fp8blk") == 0)   { is_mla = 1; is_fp8_blk = 1; }
    else if (strcmp(kind, "gqa-qknorm-moe-fp8blk") == 0){ is_mla = 0; is_fp8_blk = 1; }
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

    char tpath[512];
    snprintf(tpath, sizeof(tpath), "%s/tokenizer.json", out_dir);

    int ok = 0;
    if (is_fp8_blk) {
        uint32_t bs = (target_dtype > 0) ? (uint32_t)target_dtype : 64u;
        /* Amplify alternating 2D blocks so block-wise *.weight_scale_inv is actively exercised. */
        for (uint32_t l = 0u; l < m->n_layers; ++l) {
            float *wo = m->layers[l].wo;
            if (wo) {
                for (uint32_t r = 0u; r < m->hidden_dim; ++r) {
                    for (uint32_t c = 0u; c < m->hidden_dim; ++c) {
                        uint32_t par = ((r / bs) + (c / bs)) & 1u;
                        wo[(size_t)r * m->hidden_dim + c] *= par ? 4.0f : 0.25f;
                    }
                }
            }
        }
        ok = kont_model_save_safetensors_fp8_block_dir(m, out_dir, bs, bs)
          && write_moe_tokenizer_json(tpath, tok_ptrs);
    } else {
        char gpath[512];
        snprintf(gpath, sizeof(gpath), "%s/model.gguf", out_dir);
        ok = kont_model_save_gguf_ex(m, gpath, target_dtype, tok_ptrs, tok_types, KONT_MOE_FIXTURE_VOCAB, eos_id)
          && write_moe_tokenizer_json(tpath, tok_ptrs);
    }
    kont_model_destroy(m);
    return ok ? 1 : 0;
}
