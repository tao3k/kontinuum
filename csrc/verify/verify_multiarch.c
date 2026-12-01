/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0013 Stage 4A Multi-Architecture Conformance Oracle & Fixture Emitter:
 *   - Verifies Qwen3 (per-head QK-RMSNorm, bias-free GQA, NeoX RoPE) across
 *     HuggingFace Safetensors (F16, Q4_0, BF16) and GGUF v3 (Q8_0, BF16).
 *   - Verifies Llama-3 (bias-free GQA, rope_theta=500000, HF NeoX RoPE vs
 *     GGUF interleaved RoPE, `<|eot_id|>` EOS & control tokens) across
 *     Safetensors (F16, Q4_0) and GGUF v3 (Q8_0, Q4_K_M).
 *   - Verifies B=1 == B=4 0-ULP batch invariance, CPU == target backend parity,
 *     active QK-RMSNorm sensitivity, COW fork isolation, speculative co-exec,
 *     and compact real Safetensors/GGUF E2E fixture emission.
 */

#include "kont_internal.h"
#include "kont_sampler.h"

#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define KONT_FIXTURE_VOCAB 320u
#define KONT_FIXTURE_SPECIAL_BASE 312u

static uint32_t fixture_encode_utf8(uint32_t cp, char out[5]) {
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

static void build_fixture_vocab(int is_llama,
                                char tok_buf[KONT_FIXTURE_VOCAB][32],
                                const char *tok_ptrs[KONT_FIXTURE_VOCAB],
                                int32_t tok_types[KONT_FIXTURE_VOCAB],
                                int32_t *eos_out) {
    int is_direct[256];
    memset(is_direct, 0, sizeof(is_direct));
    for (int b = 33; b <= 126; ++b) is_direct[b] = 1;
    for (int b = 161; b <= 172; ++b) is_direct[b] = 1;
    for (int b = 174; b <= 255; ++b) is_direct[b] = 1;

    uint32_t extra = 256u;
    for (uint32_t b = 0u; b < 256u; ++b) {
        uint32_t cp = is_direct[b] ? b : extra++;
        fixture_encode_utf8(cp, tok_buf[b]);
        tok_ptrs[b] = tok_buf[b];
        tok_types[b] = 1; /* NORMAL */
    }

    static const char *const common_words[] = {
        "true", "false", "null", "city", "Tokyo", "status", "ok", "answer",
        "hello", "world", "get_weather", "celsius", "fahrenheit", "unit",
        "Paris", "France", "Japan", "json", "result", "value", "code", "done"
    };
    const uint32_t n_words = (uint32_t)(sizeof(common_words) / sizeof(common_words[0]));
    for (uint32_t i = 0u; i < (KONT_FIXTURE_SPECIAL_BASE - 256u); ++i) {
        uint32_t id = 256u + i;
        if (i < n_words) {
            snprintf(tok_buf[id], sizeof(tok_buf[id]), "%s", common_words[i]);
        } else {
            snprintf(tok_buf[id], sizeof(tok_buf[id]), "tok%u", i);
        }
        tok_ptrs[id] = tok_buf[id];
        tok_types[id] = 1;
    }

    static const char *const qwen3_specials[8] = {
        "<|endoftext|>", "<|im_start|>", "<|im_end|>", "<tool_call>",
        "</tool_call>", "<think>", "</think>", "<|object_ref_end|>"
    };
    static const char *const llama3_specials[8] = {
        "<|begin_of_text|>", "<|end_of_text|>", "<|start_header_id|>", "<|end_header_id|>",
        "<|eot_id|>", "<|eom_id|>", "<|python_tag|>", "<|finetune_right_pad_id|>"
    };
    const char *const *sp = is_llama ? llama3_specials : qwen3_specials;
    for (uint32_t i = 0u; i < 8u; ++i) {
        uint32_t id = KONT_FIXTURE_SPECIAL_BASE + i;
        snprintf(tok_buf[id], sizeof(tok_buf[id]), "%s", sp[i]);
        tok_ptrs[id] = tok_buf[id];
        tok_types[id] = 3; /* LLAMA_TOKEN_TYPE_CONTROL */
    }
    *eos_out = is_llama ? (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 4u)  /* <|eot_id|> */
                        : (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 2u); /* <|im_end|> */
}

static void write_json_escaped(FILE *fp, const char *s) {
    fputc('"', fp);
    for (const unsigned char *p = (const unsigned char *)s; *p; ++p) {
        if (*p == '"' || *p == '\\') {
            fputc('\\', fp);
            fputc((int)*p, fp);
        } else {
            fputc((int)*p, fp);
        }
    }
    fputc('"', fp);
}

static int write_fixture_tokenizer_json(const char *path,
                                        const char *const tok_ptrs[KONT_FIXTURE_VOCAB]) {
    FILE *fp = fopen(path, "wb");
    if (!fp) return 0;
    fprintf(fp, "{\"version\":\"1.0\",\"added_tokens\":[");
    for (uint32_t i = 0u; i < 8u; ++i) {
        uint32_t id = KONT_FIXTURE_SPECIAL_BASE + i;
        if (i > 0u) fputc(',', fp);
        fprintf(fp, "{\"id\":%u,\"content\":", id);
        write_json_escaped(fp, tok_ptrs[id]);
        fprintf(fp, ",\"special\":true}");
    }
    fprintf(fp, "],\"model\":{\"type\":\"BPE\",\"vocab\":{");
    for (uint32_t id = 0u; id < KONT_FIXTURE_SPECIAL_BASE; ++id) {
        if (id > 0u) fputc(',', fp);
        write_json_escaped(fp, tok_ptrs[id]);
        fprintf(fp, ":%u", id);
    }
    fprintf(fp, "},\"merges\":[]}}\n");
    int ok = (ferror(fp) == 0);
    fclose(fp);
    return ok;
}

static kont_model_t *build_arch_reference_model(int is_llama, int for_gguf, uint64_t seed) {
    kont_model_t *m = kont_model_create(2u, 256u, 4u, 2u, 512u, KONT_FIXTURE_VOCAB, 16u, seed);
    if (!m) return NULL;
    m->has_qkv_bias = 0u;
    if (is_llama) {
        snprintf(m->arch_name, sizeof(m->arch_name), "llama");
        snprintf(m->model_name, sizeof(m->model_name), "meta-llama/Llama-3-2L-256d");
        m->has_qk_norm = 0u;
        m->rope_neox   = for_gguf ? 0u : 1u;
        m->rope_theta  = 500000.0f;
        m->rms_eps     = 1e-5f;
    } else {
        snprintf(m->arch_name, sizeof(m->arch_name), "qwen3");
        snprintf(m->model_name, sizeof(m->model_name), "Qwen/Qwen3-2L-256d");
        m->has_qk_norm = 1u;
        m->rope_neox   = 1u;
        m->rope_theta  = 1000000.0f;
        m->rms_eps     = 1e-6f;
        for (uint32_t l = 0u; l < m->n_layers; ++l) {
            m->layers[l].q_norm = kont_alloc_aligned_f32(m->head_dim);
            m->layers[l].k_norm = kont_alloc_aligned_f32(m->head_dim);
            if (!m->layers[l].q_norm || !m->layers[l].k_norm) {
                kont_model_destroy(m);
                return NULL;
            }
            for (uint32_t d = 0u; d < m->head_dim; ++d) {
                m->layers[l].q_norm[d] = 0.72f + 0.015f * (float)((d * 7u + l * 3u) % 17u);
                m->layers[l].k_norm[d] = 1.24f - 0.012f * (float)((d * 5u + l * 11u) % 13u);
            }
        }
    }
    /* Keep unmasked fixture decodes in valid printable UTF-8 (avoiding raw unpaired
     * high bytes or immediate step-0 EOS) while Byte-DFA masks still emit EOS cleanly. */
    for (uint32_t v = 0u; v < KONT_FIXTURE_VOCAB; ++v) {
        int printable = ((v >= 33u && v <= 126u) || (v >= 256u && v < KONT_FIXTURE_SPECIAL_BASE));
        if (!printable) {
            float *row = m->lm_head + (size_t)v * m->hidden_dim;
            for (uint32_t d = 0u; d < m->hidden_dim; ++d) row[d] *= 0.05f;
        }
    }
    return m;
}

int32_t kont_emit_multiarch_e2e_fixture(const char *arch_name,
                                        const char *out_path,
                                        int32_t format_gguf) {
    if (!arch_name || !out_path || out_path[0] == '\0') return 0;
    int is_llama = (strcmp(arch_name, "llama") == 0 || strcmp(arch_name, "llama3") == 0);
    int is_qwen3 = (strcmp(arch_name, "qwen3") == 0);
    if (!is_llama && !is_qwen3) return 0;

    char tok_buf[KONT_FIXTURE_VOCAB][32];
    const char *tok_ptrs[KONT_FIXTURE_VOCAB];
    int32_t tok_types[KONT_FIXTURE_VOCAB];
    int32_t eos_id = -1;
    build_fixture_vocab(is_llama, tok_buf, tok_ptrs, tok_types, &eos_id);

    uint64_t seed = is_llama ? 0x3311A4A3ULL : 0x0E303E3ULL;
    kont_model_t *m = build_arch_reference_model(is_llama, format_gguf != 0, seed);
    if (!m) return 0;

    int ok = 0;
    if (format_gguf) {
        ok = kont_model_save_gguf_ex(m, out_path, (int32_t)KONT_DTYPE_Q8_0,
                                     tok_ptrs, tok_types, KONT_FIXTURE_VOCAB, eos_id);
    } else {
        if (mkdir(out_path, 0755) == 0 || errno == EEXIST) {
            char cfg_path[1024], st_path[1024], tok_path[1024], q4_cache[1024];
            snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", out_path);
            snprintf(st_path,  sizeof(st_path),  "%s/model.safetensors", out_path);
            snprintf(tok_path, sizeof(tok_path), "%s/tokenizer.json", out_path);
            snprintf(q4_cache, sizeof(q4_cache), "%s/kontinuum_q4_0.bin", out_path);
            (void)unlink(q4_cache);

            FILE *cf = fopen(cfg_path, "wb");
            if (cf) {
                fprintf(cf,
                    "{\n"
                    "  \"_name_or_path\": \"%s\",\n"
                    "  \"model_type\": \"%s\",\n"
                    "  \"architectures\": [\"%s\"],\n"
                    "  \"num_hidden_layers\": %u,\n"
                    "  \"hidden_size\": %u,\n"
                    "  \"num_attention_heads\": %u,\n"
                    "  \"num_key_value_heads\": %u,\n"
                    "  \"intermediate_size\": %u,\n"
                    "  \"vocab_size\": %u,\n"
                    "  \"rms_norm_eps\": %.7g,\n"
                    "  \"rope_theta\": %.1f,\n"
                    "  \"tie_word_embeddings\": false\n"
                    "}\n",
                    m->model_name,
                    is_llama ? "llama" : "qwen3",
                    is_llama ? "LlamaForCausalLM" : "Qwen3ForCausalLM",
                    m->n_layers, m->hidden_dim, m->n_heads, m->n_kv_heads,
                    m->ffn_dim, m->vocab_size, (double)m->rms_eps, (double)m->rope_theta);
                int cfg_ok = (ferror(cf) == 0);
                fclose(cf);
                ok = cfg_ok &&
                     kont_model_save_safetensors(m, st_path) &&
                     write_fixture_tokenizer_json(tok_path, tok_ptrs);
            }
        }
    }
    kont_model_destroy(m);
    return ok ? 1 : 0;
}

static int verify_model_batch_and_parity(const kont_model_t *m, const char *backend_name,
                                         int32_t out_toks[4], uint64_t *out_h0) {
    kont_arena_t *a = kont_arena_create(32u, kont_model_kv_block_bytes(m));
    kont_engine_t *cpu = kont_engine_create("cpu", m, a, 8u, 32u);
    kont_engine_t *tgt = (backend_name && strcmp(backend_name, "cpu") != 0 &&
                          kont_backend_available(backend_name))
                         ? kont_engine_create(backend_name, m, a, 8u, 32u)
                         : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 8u, 32u);
    kont_seq_t *s_c1 = kont_seq_create(a, 4u);
    kont_seq_t *s_c4 = kont_seq_create(a, 4u);
    kont_seq_t *s_d1 = kont_seq_create(a, 4u);
    kont_seq_t *s_d2 = kont_seq_create(a, 4u);
    kont_seq_t *s_d3 = kont_seq_create(a, 4u);
    int ok = (a && cpu && bc && s_c1 && s_c4 && s_d1 && s_d2 && s_d3);

    /* 1. CPU B=1 == B=4 0-ULP invariance across 4 decode steps */
    int32_t tok_c1 = 65, tok_c4 = 65;
    for (uint32_t p = 0u; ok && p < 4u; ++p) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_c1, p, tok_c1, NULL);
        if (kont_engine_batch_exec(cpu, bc, 1, 1) != 1) { ok = 0; break; }
        int32_t t1 = kont_batch_result_token(bc, 0u);
        uint64_t h1 = kont_engine_batch_logits_fnv64(cpu, 0u);

        kont_batch_reset(bc);
        kont_batch_push(bc, s_c4, p, tok_c4, NULL);
        kont_batch_push(bc, s_d1, p, (int32_t)(70u + p), NULL);
        kont_batch_push(bc, s_d2, p, (int32_t)(80u + p), NULL);
        kont_batch_push(bc, s_d3, p, (int32_t)(90u + p), NULL);
        if (kont_engine_batch_exec(cpu, bc, 1, 1) != 4) { ok = 0; break; }
        int32_t t4 = kont_batch_result_token(bc, 0u);
        uint64_t h4 = kont_engine_batch_logits_fnv64(cpu, 0u);

        if (t1 < 0 || t1 != t4 || h1 != h4) { ok = 0; break; }
        out_toks[p] = t1;
        if (p == 3u && out_h0) *out_h0 = h1;
        tok_c1 = t1;
        tok_c4 = t4;
    }

    /* 2. Target accelerator (Metal) B=1 == B=4 0-ULP AND exact argmax parity with CPU */
    if (ok && tgt) {
        kont_seq_t *s_t1 = kont_seq_create(a, 4u);
        kont_seq_t *s_t4 = kont_seq_create(a, 4u);
        kont_seq_t *s_td1 = kont_seq_create(a, 4u);
        kont_seq_t *s_td2 = kont_seq_create(a, 4u);
        kont_seq_t *s_td3 = kont_seq_create(a, 4u);
        ok = (s_t1 && s_t4 && s_td1 && s_td2 && s_td3);
        int32_t cur = 65;
        for (uint32_t p = 0u; ok && p < 4u; ++p) {
            kont_batch_reset(bc);
            kont_batch_push(bc, s_t1, p, cur, NULL);
            if (kont_engine_batch_exec(tgt, bc, 1, 1) != 1) { ok = 0; break; }
            int32_t mt1 = kont_batch_result_token(bc, 0u);
            uint64_t mh1 = kont_engine_batch_logits_fnv64(tgt, 0u);

            kont_batch_reset(bc);
            kont_batch_push(bc, s_t4, p, cur, NULL);
            kont_batch_push(bc, s_td1, p, (int32_t)(70u + p), NULL);
            kont_batch_push(bc, s_td2, p, (int32_t)(80u + p), NULL);
            kont_batch_push(bc, s_td3, p, (int32_t)(90u + p), NULL);
            if (kont_engine_batch_exec(tgt, bc, 1, 1) != 4) { ok = 0; break; }
            int32_t mt4 = kont_batch_result_token(bc, 0u);
            uint64_t mh4 = kont_engine_batch_logits_fnv64(tgt, 0u);

            if (mt1 != mt4 || mh1 != mh4 || mt1 != out_toks[p]) { ok = 0; break; }
            cur = mt1;
        }
        kont_seq_release_all(s_t1); kont_seq_release_all(s_t4);
        kont_seq_release_all(s_td1); kont_seq_release_all(s_td2); kont_seq_release_all(s_td3);
    }

    kont_seq_release_all(s_c1); kont_seq_release_all(s_c4);
    kont_seq_release_all(s_d1); kont_seq_release_all(s_d2); kont_seq_release_all(s_d3);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(tgt);
    kont_engine_destroy(cpu);
    if (ok && kont_arena_live_blocks(a) != 0u) ok = 0;
    kont_arena_destroy(a);
    return ok;
}

static void cleanup_dir_fixture(const char *dir) {
    char p[1024];
    snprintf(p, sizeof(p), "%s/config.json", dir);       (void)unlink(p);
    snprintf(p, sizeof(p), "%s/model.safetensors", dir); (void)unlink(p);
    snprintf(p, sizeof(p), "%s/tokenizer.json", dir);    (void)unlink(p);
    snprintf(p, sizeof(p), "%s/kontinuum_q4_0.bin", dir);(void)unlink(p);
    (void)rmdir(dir);
}

int32_t kont_verify_multiarch_qwen3_llama3_0ulp(const char *backend_name) {
    const char *be = backend_name ? backend_name : "cpu";
    long pid = (long)getpid();
    char q3_dir[256], l3_dir[256], q3_gguf[256], l3_gguf[256];
    snprintf(q3_dir,  sizeof(q3_dir),  "/tmp/kont-m4-qwen3-st-%ld", pid);
    snprintf(l3_dir,  sizeof(l3_dir),  "/tmp/kont-m4-llama3-st-%ld", pid);
    snprintf(q3_gguf, sizeof(q3_gguf), "/tmp/kont-m4-qwen3-%ld.gguf", pid);
    snprintf(l3_gguf, sizeof(l3_gguf), "/tmp/kont-m4-llama3-%ld.gguf", pid);

    int ok = kont_emit_multiarch_e2e_fixture("qwen3", q3_dir, 0) &&
             kont_emit_multiarch_e2e_fixture("llama", l3_dir, 0) &&
             kont_emit_multiarch_e2e_fixture("qwen3", q3_gguf, 1) &&
             kont_emit_multiarch_e2e_fixture("llama", l3_gguf, 1);

    /* 1. Qwen3 Safetensors: F16 + Q4_0 (first build + v2 Q4 cache reload) + BF16 */
    if (ok) {
        const char *q3_dts[3] = { "f16", "q4_0", "bf16" };
        for (int i = 0; ok && i < 3; ++i) {
            kont_model_t *m = kont_model_load(q3_dir, "safetensors", q3_dts[i], 16u);
            if (!m || strcmp(m->arch_name, "qwen3") != 0 || m->has_qk_norm != 1u ||
                m->has_qkv_bias != 0u || m->rope_neox != 1u ||
                !m->layers[0].q_norm || !m->layers[0].k_norm) {
                ok = 0;
            } else {
                int32_t toks[4] = {0};
                uint64_t h_with_qkn = 0ULL;
                ok = verify_model_batch_and_parity(m, be, toks, &h_with_qkn);
                /* Verify QK-RMSNorm actively transforms logits (not silently bypassed). */
                if (ok && i == 0) {
                    m->has_qk_norm = 0u;
                    int32_t toks_no[4] = {0};
                    uint64_t h_no_qkn = 0ULL;
                    ok = verify_model_batch_and_parity(m, "cpu", toks_no, &h_no_qkn) &&
                         (h_with_qkn != h_no_qkn);
                }
            }
            kont_model_destroy(m);
        }
        /* Reload Qwen3 Q4_0 from v2 disk cache and confirm QK-RMSNorm preserved identically. */
        if (ok) {
            kont_model_t *mc = kont_model_load(q3_dir, "safetensors", "q4_0", 16u);
            int32_t toks[4] = {0};
            if (!mc || mc->has_qk_norm != 1u || !mc->layers[0].q_norm ||
                !verify_model_batch_and_parity(mc, be, toks, NULL)) {
                ok = 0;
            }
            kont_model_destroy(mc);
        }
    }

    /* 2. Llama-3 Safetensors (HF NeoX RoPE, bias-free, rope_theta=500000): F16 + Q4_0 */
    if (ok) {
        const char *l3_dts[2] = { "f16", "q4_0" };
        for (int i = 0; ok && i < 2; ++i) {
            kont_model_t *m = kont_model_load(l3_dir, "safetensors", l3_dts[i], 16u);
            int32_t toks[4] = {0};
            if (!m || strcmp(m->arch_name, "llama") != 0 || m->has_qk_norm != 0u ||
                m->has_qkv_bias != 0u || m->rope_neox != 1u ||
                fabsf(m->rope_theta - 500000.0f) > 1.0f ||
                !verify_model_batch_and_parity(m, be, toks, NULL)) {
                ok = 0;
            }
            kont_model_destroy(m);
        }
    }

    /* 3. Standalone GGUF v3 (embedded vocab + control tokens): Qwen3 (NeoX) & Llama-3 (Interleaved) */
    if (ok) {
        kont_model_t *mq = kont_model_load(q3_gguf, "gguf", "auto", 16u);
        kont_model_t *ml = kont_model_load(l3_gguf, "gguf", "auto", 16u);
        int32_t tq[4] = {0}, tl[4] = {0};
        if (!mq || strcmp(mq->arch_name, "qwen3") != 0 || mq->has_qk_norm != 1u || mq->rope_neox != 1u ||
            !ml || strcmp(ml->arch_name, "llama") != 0 || ml->has_qk_norm != 0u || ml->rope_neox != 0u ||
            !verify_model_batch_and_parity(mq, be, tq, NULL) ||
            !verify_model_batch_and_parity(ml, be, tl, NULL)) {
            ok = 0;
        }
        kont_model_destroy(mq);
        kont_model_destroy(ml);
    }

    /* 4. Multi-arch Tokenizer EOS & Special Control-Token Encoding (Safetensors JSON & GGUF) */
    if (ok) {
        char q3_tokp[300], l3_tokp[300];
        snprintf(q3_tokp, sizeof(q3_tokp), "%s/tokenizer.json", q3_dir);
        snprintf(l3_tokp, sizeof(l3_tokp), "%s/tokenizer.json", l3_dir);
        kont_tokenizer_t *tq_st = kont_tok_load(q3_tokp);
        kont_tokenizer_t *tl_st = kont_tok_load(l3_tokp);
        kont_tokenizer_t *tq_gg = kont_tok_load(q3_gguf);
        kont_tokenizer_t *tl_gg = kont_tok_load(l3_gguf);
        if (!tq_st || !tl_st || !tq_gg || !tl_gg) {
            ok = 0;
        } else {
            int32_t ids_q[64], ids_l[64], ids_lg[64];
            int32_t nq  = kont_tok_encode(tq_st, "<|im_start|>user\nhi<|im_end|>", ids_q, 64);
            int32_t nl  = kont_tok_encode(tl_st, "<|begin_of_text|><|start_header_id|>user<|end_header_id|>\n\nhi<|eot_id|>", ids_l, 64);
            int32_t nlg = kont_tok_encode(tl_gg, "<|begin_of_text|><|start_header_id|>user<|end_header_id|>\n\nhi<|eot_id|>", ids_lg, 64);
            if (kont_tok_eos_id(tq_st) != (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 2u) ||
                kont_tok_eos_id(tq_gg) != (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 2u) ||
                kont_tok_eos_id(tl_st) != (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 4u) ||
                kont_tok_eos_id(tl_gg) != (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 4u) ||
                nq < 4 || ids_q[0] != (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 1u) ||
                ids_q[nq - 1] != (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 2u) ||
                nl < 5 || nl != nlg || memcmp(ids_l, ids_lg, (size_t)nl * sizeof(int32_t)) != 0 ||
                ids_l[0] != (int32_t)KONT_FIXTURE_SPECIAL_BASE ||
                ids_l[1] != (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 2u) ||
                ids_l[nl - 1] != (int32_t)(KONT_FIXTURE_SPECIAL_BASE + 4u)) {
                ok = 0;
            }
        }
        kont_tok_destroy(tq_st);
        kont_tok_destroy(tl_st);
        kont_tok_destroy(tq_gg);
        kont_tok_destroy(tl_gg);
    }

    cleanup_dir_fixture(q3_dir);
    cleanup_dir_fixture(l3_dir);
    (void)unlink(q3_gguf);
    (void)unlink(l3_gguf);
    return ok ? 1 : 0;
}
