/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0025 Hybrid Gated DeltaNet Linear-Attention SSM + GQA + Sparse MoE
 * Conformance Oracle (0-ULP Chunked Prefill, Mid-Block COW Fork, O(1)
 * Semantic Rollback, DRAM Offload/Restore, Tier-3 Merkle Disk Warm-Boot,
 * High-Dim Spill, All 8 Quantized GGUF v3 Dtypes & Live E2E Fixture Emitter).
 */

#include "kont_internal.h"

#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define KONT_SSM_FIXTURE_VOCAB 320u
#define KONT_SSM_FIXTURE_SPECIAL_BASE 312u

static uint32_t ssm_encode_utf8(uint32_t cp, char out[5]) {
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

static void build_ssm_fixture_vocab(char tok_buf[KONT_SSM_FIXTURE_VOCAB][32],
                                    const char *tok_ptrs[KONT_SSM_FIXTURE_VOCAB],
                                    int32_t tok_types[KONT_SSM_FIXTURE_VOCAB],
                                    int32_t *eos_out) {
    int is_direct[256];
    memset(is_direct, 0, sizeof(is_direct));
    for (int b = 33; b <= 126; ++b) is_direct[b] = 1;
    for (int b = 161; b <= 172; ++b) is_direct[b] = 1;
    for (int b = 174; b <= 255; ++b) is_direct[b] = 1;

    uint32_t extra = 256u;
    for (uint32_t b = 0u; b < 256u; ++b) {
        uint32_t cp = is_direct[b] ? b : extra++;
        ssm_encode_utf8(cp, tok_buf[b]);
        tok_ptrs[b] = tok_buf[b];
        tok_types[b] = 1;
    }

    static const char *const words[] = {
        "true", "false", "null", "status", "ok", "answer", "hello", "world",
        "json", "result", "value", "code", "done", "hybrid", "deltanet", "ssm"
    };
    const uint32_t nw = (uint32_t)(sizeof(words) / sizeof(words[0]));
    for (uint32_t i = 0u; i < (KONT_SSM_FIXTURE_SPECIAL_BASE - 256u); ++i) {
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
        uint32_t id = KONT_SSM_FIXTURE_SPECIAL_BASE + i;
        snprintf(tok_buf[id], sizeof(tok_buf[id]), "%s", specials[i]);
        tok_ptrs[id] = tok_buf[id];
        tok_types[id] = 3;
    }
    *eos_out = (int32_t)(KONT_SSM_FIXTURE_SPECIAL_BASE + 2u);
}

static void ssm_wr_json_str(FILE *fp, const char *s) {
    fputc('"', fp);
    for (const unsigned char *p = (const unsigned char *)s; *p; ++p) {
        if (*p == '"' || *p == '\\') fputc('\\', fp);
        fputc((int)*p, fp);
    }
    fputc('"', fp);
}

static int write_ssm_tokenizer_json(const char *path,
                                    const char *const tok_ptrs[KONT_SSM_FIXTURE_VOCAB]) {
    FILE *fp = fopen(path, "wb");
    if (!fp) return 0;
    fprintf(fp, "{\"version\":\"1.0\",\"added_tokens\":[");
    for (uint32_t i = 0u; i < 8u; ++i) {
        uint32_t id = KONT_SSM_FIXTURE_SPECIAL_BASE + i;
        if (i > 0u) fputc(',', fp);
        fprintf(fp, "{\"id\":%u,\"content\":", id);
        ssm_wr_json_str(fp, tok_ptrs[id]);
        fprintf(fp, ",\"special\":true}");
    }
    fprintf(fp, "],\"model\":{\"type\":\"BPE\",\"vocab\":{");
    for (uint32_t i = 0u; i < KONT_SSM_FIXTURE_VOCAB; ++i) {
        if (i > 0u) fputc(',', fp);
        ssm_wr_json_str(fp, tok_ptrs[i]);
        fprintf(fp, ":%u", i);
    }
    fprintf(fp, "},\"merges\":[]}}\n");
    fclose(fp);
    return 1;
}

static int check_logits_nonzero_and_equal(const float *cand, const float *ref, uint32_t V) {
    if (!cand || !ref) return 0;
    float max_abs = 0.0f;
    for (uint32_t v = 0u; v < V; ++v) {
        if (isnan(cand[v]) || isinf(cand[v])) return 0;
        float a = fabsf(cand[v]);
        if (a > max_abs) max_abs = a;
    }
    if (max_abs <= 1e-4f) return 0;
    return (memcmp(cand, ref, (size_t)V * sizeof(float)) == 0) ? 1 : 0;
}

static int verify_hybrid_model_full_invariants(const char *backend_name,
                                               const kont_model_t *m,
                                               uint32_t salt,
                                               int check_tier3) {
    const uint32_t V      = m->vocab_size;
    const uint32_t tpb    = m->tokens_per_block;
    const uint32_t bpb    = kont_model_kv_block_bytes(m);
    const uint32_t chunk  = 4u * tpb;   /* 16 tokens = 4 full finalized blocks */
    const uint32_t tail   = 3u;         /* 3 mid-block tokens (pos 16, 17, 18) */
    const uint32_t total  = chunk + tail;
    const uint32_t max_seq = total + 16u;
    const uint32_t max_blks = (max_seq + tpb - 1u) / tpb + 2u;
    const uint32_t B_max  = (chunk > 8u) ? chunk : 8u;

    if (bpb == 0u || (bpb % KONT_CACHELINE) != 0u) return 0;

    kont_arena_t *arena = kont_arena_create(256u, bpb);
    kont_engine_t *eng  = arena ? kont_engine_create(backend_name, m, arena, B_max, max_seq) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, B_max, max_seq);
    float    *ref_logits = (float *)calloc(V, sizeof(float));
    uint32_t *prompt     = (uint32_t *)calloc(total, sizeof(uint32_t));
    if (!arena || !eng || !bc || !ref_logits || !prompt) {
        free(prompt); free(ref_logits);
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        if (arena) kont_arena_destroy(arena);
        return 0;
    }

    for (uint32_t i = 0u; i < total; ++i) prompt[i] = (i * 17u + 5u + salt) % V;

    int ok = 1;
    int32_t ref_tok = -1;

    /* 1. Serial B=1 reference across all 19 tokens (4 finalized blocks + 3 mid-block tokens) */
    kont_seq_t *s_serial = kont_seq_create(arena, max_blks);
    if (!s_serial) ok = 0;
    for (uint32_t p = 0u; ok && p < total; ++p) {
        kont_batch_reset(bc);
        int want_l = (p + 1u == total) ? 1 : 0;
        if (kont_batch_push(bc, s_serial, p, (int32_t)prompt[p], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, want_l) != 1) {
            ok = 0; break;
        }
        if (want_l) {
            ref_tok = kont_batch_result_token(bc, 0u);
            const float *lp = kont_engine_batch_logits_ptr(eng, 0u);
            if (!lp) ok = 0;
            else memcpy(ref_logits, lp, (size_t)V * sizeof(float));
        }
    }
    if (ok && !check_logits_nonzero_and_equal(ref_logits, ref_logits, V)) ok = 0;

    /* 2. Single-wave chunked prefill (B = 16 crossing 4 block boundaries!) + 3 decode steps */
    kont_seq_t *s_chunk = ok ? kont_seq_create(arena, max_blks) : NULL;
    if (ok && !s_chunk) ok = 0;
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t p = 0u; p < chunk; ++p) {
            if (kont_batch_push(bc, s_chunk, p, (int32_t)prompt[p], NULL) < 0) { ok = 0; break; }
        }
        if (ok && kont_engine_batch_exec(eng, bc, 1, 0) != (int32_t)chunk) ok = 0;
    }
    /* Mid-block COW fork at pos = 17 (after stepping pos = 16 inside active block 4) */
    kont_seq_t *s_mid_a = NULL, *s_mid_b = NULL;
    if (ok) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, s_chunk, chunk, (int32_t)prompt[chunk], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, 0) != 1) ok = 0;
    }
    if (ok) {
        s_mid_a = kont_seq_fork(s_chunk);
        s_mid_b = kont_seq_fork(s_chunk);
        if (!s_mid_a || !s_mid_b) ok = 0;
    }
    /* Diverge s_mid_b FIRST (triggers mid-block COW on s_mid_b) and confirm s_mid_a is untouched! */
    if (ok) {
        for (uint32_t s = 1u; ok && s < tail; ++s) {
            kont_batch_reset(bc);
            int32_t alt_tok = (int32_t)((prompt[chunk + s] + 19u) % V);
            if (kont_batch_push(bc, s_mid_b, chunk + s, alt_tok, NULL) < 0 ||
                kont_batch_push(bc, s_mid_a, chunk + s, (int32_t)prompt[chunk + s], NULL) < 0 ||
                kont_engine_batch_exec(eng, bc, 1, (s + 1u == tail) ? 1 : 0) != 2) {
                ok = 0; break;
            }
        }
        if (ok) {
            const float *lp_a = kont_engine_batch_logits_ptr(eng, 1u);
            if (kont_batch_result_token(bc, 1u) != ref_tok ||
                !check_logits_nonzero_and_equal(lp_a, ref_logits, V)) {
                ok = 0;
            }
        }
    }

    /* 3. Concurrent B=8 multi-branch batch forked at block boundary `pos = chunk` */
    kont_seq_t *s_par_root = ok ? kont_seq_fork_prefix(s_chunk, 4u) : NULL;
    kont_seq_t *forks[8] = {0};
    if (ok && !s_par_root) ok = 0;
    for (uint32_t b = 0u; ok && b < 8u; ++b) {
        forks[b] = kont_seq_fork(s_par_root);
        if (!forks[b]) ok = 0;
    }
    for (uint32_t s = 0u; ok && s < tail; ++s) {
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < 8u; ++b) {
            int32_t tok = (b == 0u) ? (int32_t)prompt[chunk + s]
                                    : (int32_t)((prompt[chunk + s] + b * 7u) % V);
            if (kont_batch_push(bc, forks[b], chunk + s, tok, NULL) < 0) { ok = 0; break; }
        }
        if (ok && kont_engine_batch_exec(eng, bc, 1, (s + 1u == tail) ? 1 : 0) != 8) {
            ok = 0; break;
        }
    }
    if (ok) {
        const float *lp0 = kont_engine_batch_logits_ptr(eng, 0u);
        if (kont_batch_result_token(bc, 0u) != ref_tok ||
            !check_logits_nonzero_and_equal(lp0, ref_logits, V)) {
            ok = 0;
        }
    }

    /* 4. O(1) Semantic Block-Boundary Rollback (`kont_seq_fork_prefix(s_serial, 2)`) -> 0 recompute! */
    kont_seq_t *s_rb = ok ? kont_seq_fork_prefix(s_serial, 2u) : NULL;
    if (ok && !s_rb) ok = 0;
    for (uint32_t p = 2u * tpb; ok && p < total; ++p) {
        kont_batch_reset(bc);
        int want_l = (p + 1u == total) ? 1 : 0;
        if (kont_batch_push(bc, s_rb, p, (int32_t)prompt[p], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, want_l) != 1) {
            ok = 0; break;
        }
    }
    if (ok) {
        const float *lp_rb = kont_engine_batch_logits_ptr(eng, 0u);
        if (kont_batch_result_token(bc, 0u) != ref_tok ||
            !check_logits_nonzero_and_equal(lp_rb, ref_logits, V)) {
            ok = 0;
        }
    }

    /* 5. HBM <-> DRAM Offload & Restore across finalized blocks 0..2 */
    kont_seq_t *s_dram_src = ok ? kont_seq_fork_prefix(s_serial, 3u) : NULL;
    kont_offload_seq_t *off = (ok && s_dram_src) ? kont_seq_offload_to_dram(s_dram_src) : NULL;
    if (off) s_dram_src = NULL; /* kont_seq_offload_to_dram releases s_dram_src on commit */
    kont_seq_t *s_dram_dst = (ok && off) ? kont_seq_restore_from_dram(arena, off, max_blks) : NULL;
    if (off) kont_offload_seq_destroy(off);
    if (s_dram_src) (void)kont_seq_release_all(s_dram_src);
    if (ok && !s_dram_dst) ok = 0;
    for (uint32_t p = 3u * tpb; ok && p < total; ++p) {
        kont_batch_reset(bc);
        int want_l = (p + 1u == total) ? 1 : 0;
        if (kont_batch_push(bc, s_dram_dst, p, (int32_t)prompt[p], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, want_l) != 1) {
            ok = 0; break;
        }
    }
    if (ok) {
        const float *lp_dr = kont_engine_batch_logits_ptr(eng, 0u);
        if (kont_batch_result_token(bc, 0u) != ref_tok ||
            !check_logits_nonzero_and_equal(lp_dr, ref_logits, V)) {
            ok = 0;
        }
    }

    /* 6. Tier-3 Content-Addressed SHA-256 Merkle Disk Warm-Boot (0-ULP recovery!) */
    if (ok && check_tier3) {
        char ddir[160];
        snprintf(ddir, sizeof(ddir), "/tmp/kont-hybrid-ssm-t3-%ld-%u", (long)getpid(), salt);
        kont_disk_store_t *ds = kont_disk_store_create(ddir, 64ULL * 1024ULL * 1024ULL,
                                                       bpb, tpb, kont_model_kv_dtype(m),
                                                       (uint32_t)KONT_STATE_SSM_SNAPSHOT, 0);
        if (!ds) {
            ok = 0;
        } else {
            int32_t put_n = kont_disk_store_put_seq_prefix(ds, s_par_root, prompt, chunk, "hybrid-ssm-v1");
            uint32_t loaded_blks = 0u;
            kont_seq_t *s_warm = (put_n == 4)
                ? kont_disk_store_load_prefix(ds, arena, max_blks, prompt, chunk, "hybrid-ssm-v1", &loaded_blks)
                : NULL;
            if (!s_warm || loaded_blks != 4u) {
                ok = 0;
            } else {
                for (uint32_t s = 0u; ok && s < tail; ++s) {
                    kont_batch_reset(bc);
                    int want_l = (s + 1u == tail) ? 1 : 0;
                    if (kont_batch_push(bc, s_warm, chunk + s, (int32_t)prompt[chunk + s], NULL) < 0 ||
                        kont_engine_batch_exec(eng, bc, 1, want_l) != 1) {
                        ok = 0; break;
                    }
                }
                if (ok) {
                    const float *lp_w = kont_engine_batch_logits_ptr(eng, 0u);
                    if (kont_batch_result_token(bc, 0u) != ref_tok ||
                        !check_logits_nonzero_and_equal(lp_w, ref_logits, V)) {
                        ok = 0;
                    }
                }
            }
            if (s_warm) (void)kont_seq_release_all(s_warm);
            kont_disk_store_destroy(ds);
        }
        char rm_cmd[220];
        snprintf(rm_cmd, sizeof(rm_cmd), "rm -rf '%s'", ddir);
        (void)system(rm_cmd);
    }

    /* 7. Cross-backend CPU == Metal parity (< 5e-3 + exact argmax) */
    if (ok && strcmp(backend_name, "cpu") != 0) {
        kont_engine_t *cpu_eng = kont_engine_create("cpu", m, arena, 1u, max_seq);
        kont_seq_t *cseq = cpu_eng ? kont_seq_create(arena, max_blks) : NULL;
        if (!cpu_eng || !cseq) {
            ok = 0;
        } else {
            for (uint32_t p = 0u; ok && p < total; ++p) {
                kont_batch_reset(bc);
                int want_l = (p + 1u == total) ? 1 : 0;
                if (kont_batch_push(bc, cseq, p, (int32_t)prompt[p], NULL) < 0 ||
                    kont_engine_batch_exec(cpu_eng, bc, 1, want_l) != 1) {
                    ok = 0; break;
                }
            }
            const float *clp = ok ? kont_engine_batch_logits_ptr(cpu_eng, 0u) : NULL;
            if (ok) {
                if (!clp || kont_batch_result_token(bc, 0u) != ref_tok) {
                    ok = 0;
                } else {
                    for (uint32_t v = 0u; v < V; ++v) {
                        if (fabsf(clp[v] - ref_logits[v]) > 5e-3f) { ok = 0; break; }
                    }
                }
            }
        }
        if (cseq) (void)kont_seq_release_all(cseq);
        if (cpu_eng) kont_engine_destroy(cpu_eng);
    }

    for (uint32_t b = 0u; b < 8u; ++b) if (forks[b]) (void)kont_seq_release_all(forks[b]);
    if (s_par_root) (void)kont_seq_release_all(s_par_root);
    if (s_mid_a)    (void)kont_seq_release_all(s_mid_a);
    if (s_mid_b)    (void)kont_seq_release_all(s_mid_b);
    if (s_chunk)    (void)kont_seq_release_all(s_chunk);
    if (s_rb)       (void)kont_seq_release_all(s_rb);
    if (s_dram_dst) (void)kont_seq_release_all(s_dram_dst);
    if (s_serial)   (void)kont_seq_release_all(s_serial);

    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    if (kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_arena_destroy(arena);
    free(prompt);
    free(ref_logits);
    return ok;
}

int32_t kont_verify_hybrid_ssm_0ulp(const char *backend_name) {
    if (!backend_name) return 0;

    /* A. Qwen3-Next 3:1 Hybrid DeltaNet + GQA + QK-Norm + Sigmoid+Bias Sparse MoE + Q8_0 KV */
    kont_model_t *m_hybrid = kont_model_create_hybrid_ssm(
        4u, 128u, 4u, 2u, 1u,
        4u, 32u, 32u, 4u, "SSSA",
        8u, 2u, 64u, 64u, 128u, 4u, 20262301ULL);
    if (!m_hybrid) return 0;
    int ok = (kont_model_state_kind(m_hybrid) == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
              kont_model_ssm_n_layers(m_hybrid) == 3u &&
              kont_model_layer_kind(m_hybrid, 0u) == (uint32_t)KONT_LAYER_DELTANET_SSM &&
              kont_model_layer_kind(m_hybrid, 3u) == (uint32_t)KONT_LAYER_ATTN_GQA &&
              kont_model_set_moe_routing_kind(m_hybrid, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) == 0 &&
              kont_model_set_kv_dtype(m_hybrid, (int32_t)KONT_DTYPE_Q8_0) == 0 &&
              verify_hybrid_model_full_invariants(backend_name, m_hybrid, 1u, 1));
    kont_model_destroy(m_hybrid);
    if (!ok) return 0;

    /* B. Pure DeltaNet Dense SwiGLU ("SS") */
    kont_model_t *m_pure = kont_model_create_hybrid_ssm(
        2u, 128u, 4u, 2u, 0u,
        4u, 32u, 32u, 4u, "SS",
        0u, 0u, 256u, 0u, 128u, 4u, 20262302ULL);
    if (!m_pure) return 0;
    ok = (kont_model_ssm_n_layers(m_pure) == 2u &&
          verify_hybrid_model_full_invariants(backend_name, m_pure, 2u, 0));
    kont_model_destroy(m_pure);
    if (!ok) return 0;

    /* C. High-Dim Spill Path (d_k = 80 > 64 -> exercises dynamic S_spill buffer, zero hardcoded cap!) */
    kont_model_t *m_spill = kont_model_create_hybrid_ssm(
        2u, 128u, 4u, 2u, 1u,
        2u, 80u, 64u, 4u, "SA",
        0u, 0u, 256u, 0u, 128u, 4u, 20262303ULL);
    if (!m_spill) return 0;
    ok = (kont_model_set_kv_dtype(m_spill, (int32_t)KONT_DTYPE_F16) == 0 &&
          verify_hybrid_model_full_invariants(backend_name, m_spill, 3u, 0));
    kont_model_destroy(m_spill);
    return ok ? 1 : 0;
}

int32_t kont_verify_hybrid_ssm_gguf_0ulp(const char *backend_name) {
    if (!backend_name) return 0;

    /* 256-aligned hidden & FFN dimensions so ALL 8 dtypes (incl. Q4_K_M & Q6_K) work natively! */
    kont_model_t *m_ref = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u,
        4u, 64u, 64u, 4u, "SSSA",
        8u, 2u, 256u, 256u, 160u, 4u, 20262310ULL);
    if (!m_ref) return 0;
    if (kont_model_set_moe_routing_kind(m_ref, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0) {
        kont_model_destroy(m_ref);
        return 0;
    }

    const int32_t all_dts[8] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0, KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K
    };

    char path[160];
    int ok = 1;
    for (uint32_t di = 0u; ok && di < 8u; ++di) {
        snprintf(path, sizeof(path), "/tmp/kont-hybrid-ssm-gguf-%ld-%u.gguf", (long)getpid(), di);
        if (!kont_model_save_gguf(m_ref, path, all_dts[di])) { ok = 0; break; }
        kont_model_t *m_gguf = kont_model_load(path, "auto", "auto", 4u);
        unlink(path);
        if (!m_gguf) { ok = 0; break; }

        int hdr_ok = (m_gguf->mmap_base != NULL &&
                      m_gguf->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
                      m_gguf->weight_dtype == (uint32_t)all_dts[di] &&
                      m_gguf->ssm_n_layers == 3u &&
                      m_gguf->attn_n_layers == 1u &&
                      m_gguf->n_routed_experts == 8u &&
                      m_gguf->has_qk_norm == 1u &&
                      kont_model_set_kv_dtype(m_gguf, (int32_t)KONT_DTYPE_Q8_0) == 0);
        if (!hdr_ok || !verify_hybrid_model_full_invariants(backend_name, m_gguf, 10u + di, 0)) {
            ok = 0;
        }
        kont_model_destroy(m_gguf);
    }

    kont_model_destroy(m_ref);
    return ok ? 1 : 0;
}

int32_t kont_emit_hybrid_ssm_e2e_fixture(const char *out_dir, int32_t target_dtype) {
    if (!out_dir || out_dir[0] == '\0') return 0;
    if (mkdir(out_dir, 0755) != 0 && errno != EEXIST) return 0;

    char tok_buf[KONT_SSM_FIXTURE_VOCAB][32];
    const char *tok_ptrs[KONT_SSM_FIXTURE_VOCAB];
    int32_t tok_types[KONT_SSM_FIXTURE_VOCAB];
    int32_t eos_id = -1;
    build_ssm_fixture_vocab(tok_buf, tok_ptrs, tok_types, &eos_id);

    kont_model_t *m = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u,
        4u, 64u, 64u, 4u, "SSSA",
        8u, 2u, 256u, 256u, KONT_SSM_FIXTURE_VOCAB, 16u, 20262399ULL);
    if (!m) return 0;
    (void)kont_model_set_moe_routing_kind(m, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
    snprintf(m->model_name, sizeof(m->model_name), "qwen3next-deltanet-moe-e2e");

    char gguf_path[512];
    char tok_path[512];
    snprintf(gguf_path, sizeof(gguf_path), "%s/model.gguf", out_dir);
    snprintf(tok_path, sizeof(tok_path), "%s/tokenizer.json", out_dir);

    int32_t save_st_dt = (target_dtype == (int32_t)KONT_DTYPE_F32 ||
                          target_dtype == (int32_t)KONT_DTYPE_F16 ||
                          target_dtype == (int32_t)KONT_DTYPE_BF16 ||
                          target_dtype == (int32_t)KONT_DTYPE_FP8_E4M3)
                             ? target_dtype : (int32_t)KONT_DTYPE_F32;
    int ok = kont_model_save_gguf_ex(m, gguf_path, target_dtype, tok_ptrs, tok_types, KONT_SSM_FIXTURE_VOCAB, eos_id) &&
             kont_model_save_hybrid_ssm_safetensors_dir(m, out_dir, save_st_dt, 1, 1) &&
             write_ssm_tokenizer_json(tok_path, tok_ptrs);
    kont_model_destroy(m);
    return ok ? 1 : 0;
}

int32_t kont_emit_hybrid_ssm_fp8_block_e2e_fixture(const char *out_dir,
                                                   uint32_t block_r, uint32_t block_c,
                                                   int32_t split_qkv, int32_t per_expert_moe) {
    if (!out_dir || out_dir[0] == '\0' || block_r == 0u || block_c == 0u) return 0;
    if (mkdir(out_dir, 0755) != 0 && errno != EEXIST) return 0;

    char tok_buf[KONT_SSM_FIXTURE_VOCAB][32];
    const char *tok_ptrs[KONT_SSM_FIXTURE_VOCAB];
    int32_t tok_types[KONT_SSM_FIXTURE_VOCAB];
    int32_t eos_id = -1;
    build_ssm_fixture_vocab(tok_buf, tok_ptrs, tok_types, &eos_id);

    /* Non-multiple moe_ffn_dim=96 when block_r=64 exercises exact GCD expert-scale refinement live! */
    uint32_t moe_ffn = (block_r == 64u) ? 96u : 128u;
    kont_model_t *m = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u,
        4u, 64u, 64u, 4u, "SSSA",
        8u, 2u, moe_ffn, 128u, KONT_SSM_FIXTURE_VOCAB, 16u, 20262999ULL);
    if (!m) return 0;
    (void)kont_model_set_moe_routing_kind(m, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
    snprintf(m->model_name, sizeof(m->model_name), "hybrid-deltanet-moe-fp8blk-e2e");

    /* Amplify alternating 2D blocks so block-wise *.weight_scale_inv is actively exercised. */
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        float *wo = m->layers[l].wo;
        if (wo) {
            for (uint32_t r = 0u; r < m->hidden_dim; ++r) {
                for (uint32_t c = 0u; c < m->hidden_dim; ++c) {
                    uint32_t par = ((r / block_r) + (c / block_c)) & 1u;
                    wo[(size_t)r * m->hidden_dim + c] *= par ? 4.0f : 0.25f;
                }
            }
        }
    }

    char tok_path[512];
    snprintf(tok_path, sizeof(tok_path), "%s/tokenizer.json", out_dir);
    int ok = kont_model_save_hybrid_ssm_fp8_block_dir(m, out_dir, block_r, block_c, split_qkv, per_expert_moe) &&
             write_ssm_tokenizer_json(tok_path, tok_ptrs);
    kont_model_destroy(m);
    return ok ? 1 : 0;
}
