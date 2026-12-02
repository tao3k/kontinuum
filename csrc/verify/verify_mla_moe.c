/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 & Multi-Backend Oracle for Orthogonal Frontier Primitives:
 * MLA / DSA Sparse-MLA (`KONT_STATE_MLA_LATENT`), GQA (+ QK-Norm), and
 * 0-ULP Sparse MoE (Softmax & Sigmoid + Auxiliary-Free Expert-Bias)
 * (ADR-0018; Quint Spec #26; Lean Thms 87--92).
 *
 * Verifies:
 *   1. Fail-closed rejections: `32 !| latent_dim` for Q8_0 MLA, `sparse_topk_blocks == 1`,
 *      and invalid `moe_routing_kind`.
 *   2. Weight-Absorbed MLA == Decompressed Full-KV Reference (Lean Thm 87).
 *   3. Exact MLA latent slab compression vs PagedKV + exact 17/32 Q8_0 ratio.
 *   4. Bit-exact `B=1 == B=8` `memcmp == 0` 0-ULP batch invariance + COW fork +
 *      HBM<->DRAM offload/restore + Tier-3 Disk warm-boot parity across:
 *      (a) Dense MLA + Softmax MoE (`F32` / `F16` / `Q8_0`),
 *      (b) Dense MLA + Sigmoid + Aux-Free Bias MoE (`Q8_0`),
 *      (c) DSA Sparse-MLA (`sparse_topk_blocks = 3` over 6 latent blocks) + Sigmoid+Bias MoE,
 *      (d) Orthogonal `GQA + QK-Norm + Sigmoid+Bias Sparse MoE` (`KONT_STATE_PAGED_KV`, `Q8_0`),
 *      (e) Unbounded expert scaling (`E = 264 > 256`, `K = 4`) proving zero hardcoded 256-expert cap.
 */

#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include "kont_internal.h"

#include <dirent.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void mla_rm_tree(const char *root) {
    DIR *d = opendir(root);
    if (!d) return;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        char p[1024];
        snprintf(p, sizeof(p), "%s/%s", root, de->d_name);
        struct stat st;
        if (stat(p, &st) == 0 && S_ISDIR(st.st_mode)) {
            mla_rm_tree(p);
            (void)rmdir(p);
        } else {
            (void)unlink(p);
        }
    }
    closedir(d);
    (void)rmdir(root);
}

static int run_model_0ulp_cow_dram_disk_matrix(const char *backend_name, kont_model_t *m,
                                               uint32_t prefix_len, uint32_t suffix_len,
                                               uint32_t max_seq, uint32_t salt,
                                               int check_disk_dram) {
    const uint32_t vocab = m->vocab_size;
    const uint32_t tpb   = m->tokens_per_block;
    const uint32_t B_par = 8u;
    const uint32_t bpb   = kont_model_kv_block_bytes(m);
    const uint32_t max_blks = (max_seq + tpb - 1u) / tpb;
    const uint32_t total_len = prefix_len + suffix_len;

    kont_arena_t *arena = kont_arena_create(128u, bpb);
    kont_engine_t *eng  = arena ? kont_engine_create(backend_name, m, arena, B_par, max_seq) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, B_par, max_seq);
    float *ref_logits   = (float *)calloc(vocab, sizeof(float));
    uint32_t *prompt    = (uint32_t *)calloc(total_len, sizeof(uint32_t));
    if (!arena || !eng || !bc || !ref_logits || !prompt) {
        free(prompt); free(ref_logits);
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        if (arena) kont_arena_destroy(arena);
        return 0;
    }

    for (uint32_t i = 0u; i < total_len; ++i) prompt[i] = (i * 11u + 5u + salt) % vocab;

    kont_seq_t *root = kont_seq_create(arena, max_blks);
    if (!root) goto fail_clean;
    for (uint32_t p = 0u; p < prefix_len; ++p) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, root, p, (int32_t)prompt[p], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, 0) != 1) {
            (void)kont_seq_release_all(root);
            goto fail_clean;
        }
    }

    /* Serial B=1 reference on COW fork */
    kont_seq_t *s_ref = kont_seq_fork(root);
    if (!s_ref) { (void)kont_seq_release_all(root); goto fail_clean; }
    int32_t ref_tok = -1;
    for (uint32_t s = 0u; s < suffix_len; ++s) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, s_ref, prefix_len + s, (int32_t)prompt[prefix_len + s], NULL) < 0 ||
            kont_engine_batch_exec(eng, bc, 1, (s + 1u == suffix_len) ? 1 : 0) != 1) {
            (void)kont_seq_release_all(s_ref);
            (void)kont_seq_release_all(root);
            goto fail_clean;
        }
        if (s + 1u == suffix_len) {
            ref_tok = kont_batch_result_token(bc, 0u);
            const float *lp = kont_engine_batch_logits_ptr(eng, 0u);
            if (!lp) {
                (void)kont_seq_release_all(s_ref);
                (void)kont_seq_release_all(root);
                goto fail_clean;
            }
            memcpy(ref_logits, lp, (size_t)vocab * sizeof(float));
        }
    }

    /* Parallel B=8 batch invariance (row 0 matches ref, rows 1..7 get distinct tokens) */
    kont_seq_t *forks[8];
    for (uint32_t b = 0u; b < B_par; ++b) forks[b] = kont_seq_fork(root);
    int ok = 1;
    for (uint32_t b = 0u; b < B_par; ++b) if (!forks[b]) ok = 0;
    if (ok) {
        for (uint32_t s = 0u; s < suffix_len; ++s) {
            kont_batch_reset(bc);
            for (uint32_t b = 0u; b < B_par; ++b) {
                int32_t tok = (b == 0u) ? (int32_t)prompt[prefix_len + s]
                                        : (int32_t)((prompt[prefix_len + s] + b * 7u) % vocab);
                if (kont_batch_push(bc, forks[b], prefix_len + s, tok, NULL) < 0) { ok = 0; break; }
            }
            if (!ok || kont_engine_batch_exec(eng, bc, 1, (s + 1u == suffix_len) ? 1 : 0) != (int32_t)B_par) {
                ok = 0; break;
            }
        }
        if (ok) {
            const float *lp0 = kont_engine_batch_logits_ptr(eng, 0u);
            if (!lp0 || kont_batch_result_token(bc, 0u) != ref_tok ||
                memcmp(lp0, ref_logits, (size_t)vocab * sizeof(float)) != 0) {
                ok = 0;
            }
        }
    }

    /* Optional HBM <-> DRAM offload/restore + Tier-3 Disk warm-boot parity */
    if (ok && check_disk_dram) {
        kont_seq_t *off_src = kont_seq_fork(root);
        kont_offload_seq_t *off = off_src ? kont_seq_offload_to_dram(off_src) : NULL;
        kont_seq_t *rest = off ? kont_seq_restore_from_dram(arena, off, max_blks) : NULL;
        if (off) kont_offload_seq_destroy(off);
        if (!rest) {
            ok = 0;
        } else {
            for (uint32_t s = 0u; s < suffix_len; ++s) {
                kont_batch_reset(bc);
                if (kont_batch_push(bc, rest, prefix_len + s, (int32_t)prompt[prefix_len + s], NULL) < 0 ||
                    kont_engine_batch_exec(eng, bc, 1, (s + 1u == suffix_len) ? 1 : 0) != 1) {
                    ok = 0; break;
                }
            }
            const float *lpd = kont_engine_batch_logits_ptr(eng, 0u);
            if (!lpd || memcmp(lpd, ref_logits, (size_t)vocab * sizeof(float)) != 0) ok = 0;
            (void)kont_seq_release_all(rest);
        }
    }

    if (ok && check_disk_dram) {
        uint32_t full_blks = prefix_len / tpb;
        char dpath[256];
        snprintf(dpath, sizeof(dpath), "/tmp/kont-verify-mla-disk-%ld-%u", (long)getpid(), salt);
        mla_rm_tree(dpath);
        kont_disk_store_t *ds = kont_disk_store_create(
            dpath, (64ULL + bpb) * (full_blks + 4ULL), bpb, tpb,
            kont_model_kv_dtype(m), m->state_kind, 0);
        if (!ds) {
            ok = 0;
        } else {
            int32_t w = kont_disk_store_put_seq_prefix(ds, root, prompt, prefix_len, "orth-dom|p|r|prod");
            uint32_t loaded = 0u;
            kont_seq_t *dseq = (w == (int32_t)full_blks)
                ? kont_disk_store_load_prefix(ds, arena, max_blks, prompt, prefix_len, "orth-dom|p|r|prod", &loaded)
                : NULL;
            if (!dseq || loaded != full_blks) {
                ok = 0;
            } else {
                for (uint32_t s = 0u; s < suffix_len; ++s) {
                    kont_batch_reset(bc);
                    if (kont_batch_push(bc, dseq, prefix_len + s, (int32_t)prompt[prefix_len + s], NULL) < 0 ||
                        kont_engine_batch_exec(eng, bc, 1, (s + 1u == suffix_len) ? 1 : 0) != 1) {
                        ok = 0; break;
                    }
                }
                const float *lpk = kont_engine_batch_logits_ptr(eng, 0u);
                if (!lpk || memcmp(lpk, ref_logits, (size_t)vocab * sizeof(float)) != 0) ok = 0;
                (void)kont_seq_release_all(dseq);
            }
            kont_disk_store_destroy(ds);
        }
        mla_rm_tree(dpath);
    }

    for (uint32_t b = 0u; b < B_par; ++b) if (forks[b]) (void)kont_seq_release_all(forks[b]);
    (void)kont_seq_release_all(s_ref);
    (void)kont_seq_release_all(root);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    if (kont_arena_live_blocks(arena) != 0u || kont_arena_dram_live_blocks(arena) != 0u) ok = 0;
    kont_arena_destroy(arena);
    free(prompt);
    free(ref_logits);
    return ok;

fail_clean:
    if (bc) kont_batch_ctx_destroy(bc);
    if (eng) kont_engine_destroy(eng);
    if (arena) kont_arena_destroy(arena);
    free(prompt);
    free(ref_logits);
    return 0;
}

static int verify_mla_moe_config(const char *backend_name, int32_t kv_dtype,
                                 uint32_t routing_kind, uint32_t sparse_topk_blocks,
                                 uint32_t prefix_len, uint32_t salt) {
    /* Scaled orthogonal MLA+MoE geometry: H=128, n_heads=4, r_kv=48, d_nope=32, d_rope=16 -> L=64 (32 | L).
     * Standard KV = 2*4*32 = 256 elems/slot -> MLA L=64 gives 4.0x compression (F16) & 7.53x (Q8_0). */
    kont_model_t *m = kont_model_create_mla_moe(
        2u, 128u, 4u, 48u, 32u, 16u, 8u, 2u, 96u, 64u, 128u, 8u, 7700ULL + salt);
    if (!m) return 0;
    if (kont_model_set_kv_dtype(m, kv_dtype) != 0 ||
        kont_model_set_moe_routing_kind(m, routing_kind) != 0 ||
        kont_model_set_mla_sparse_topk_blocks(m, sparse_topk_blocks) != 0) {
        kont_model_destroy(m);
        return 0;
    }

    if (kv_dtype == (int32_t)KONT_DTYPE_F32 && sparse_topk_blocks == 0u &&
        !kont_mla_verify_absorbed_vs_decompressed(m)) {
        kont_model_destroy(m);
        return 0;
    }

    uint32_t slot_f16 = kont_mla_slot_bytes(m->mla_latent_dim, (uint32_t)KONT_DTYPE_F16);
    uint32_t slot_q8  = kont_mla_slot_bytes(m->mla_latent_dim, (uint32_t)KONT_DTYPE_Q8_0);
    uint32_t paged_f16 = kont_kv_slot_bytes(m->kv_dim, (uint32_t)KONT_DTYPE_F16);
    if (slot_f16 >= paged_f16 || slot_q8 * 32u != slot_f16 * 17u) {
        kont_model_destroy(m);
        return 0;
    }

    int ok = run_model_0ulp_cow_dram_disk_matrix(backend_name, m, prefix_len, 4u, 64u, salt, 1);
    kont_model_destroy(m);
    return ok;
}

static int verify_gqa_qknorm_moe(const char *backend_name, int32_t kv_dtype,
                                 uint32_t routing_kind, uint32_t salt) {
    /* Orthogonal GQA + QK-Norm + Sparse MoE (`KONT_STATE_PAGED_KV`, H=128, n_h=4, n_kv=2, hd=32). */
    kont_model_t *m = kont_model_create_gqa_moe(
        2u, 128u, 4u, 2u, 1u, 8u, 2u, 96u, 64u, 128u, 8u, 8800ULL + salt);
    if (!m) return 0;
    if (kont_model_set_kv_dtype(m, kv_dtype) != 0 ||
        kont_model_set_moe_routing_kind(m, routing_kind) != 0) {
        kont_model_destroy(m);
        return 0;
    }
    int ok = run_model_0ulp_cow_dram_disk_matrix(backend_name, m, 16u, 4u, 64u, salt, 1);
    kont_model_destroy(m);
    return ok;
}

static int verify_unbounded_experts_gt_256(const char *backend_name, uint32_t salt) {
    /* Prove zero hardcoded 256-expert cap: E=264 routed experts, K=4 active, Sigmoid+Bias routing. */
    kont_model_t *m = kont_model_create_gqa_moe(
        1u, 64u, 2u, 2u, 1u, 264u, 4u, 16u, 16u, 64u, 8u, 9900ULL + salt);
    if (!m) return 0;
    if (kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0) != 0 ||
        kont_model_set_moe_routing_kind(m, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0) {
        kont_model_destroy(m);
        return 0;
    }
    int ok = run_model_0ulp_cow_dram_disk_matrix(backend_name, m, 8u, 3u, 32u, salt, 0);
    kont_model_destroy(m);
    return ok;
}

static int verify_high_rank_split8_spill(const char *backend_name, uint32_t salt) {
    /* Prove zero hardcoded r_kv <= 512 cap in Split-8 Flash-MLA (Lean Thm 107):
     * r_kv=640 > 512 triggers automatic dynamic device spill buffer on Metal. */
    kont_model_t *m = kont_model_create_mla_moe(
        1u, 128u, 4u, 640u, 32u, 32u, 4u, 2u, 64u, 32u, 64u, 8u, 10100ULL + salt);
    if (!m) return 0;
    if (kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0) != 0 ||
        kont_model_set_moe_routing_kind(m, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0) {
        kont_model_destroy(m);
        return 0;
    }
    int ok = run_model_0ulp_cow_dram_disk_matrix(backend_name, m, 12u, 3u, 32u, salt, 0);
    kont_model_destroy(m);
    return ok;
}

static int verify_fused_moe_rmsnorm_arch(const char *backend_name, kont_model_t *m) {
    if (!m) return 0;
    const uint32_t V = m->vocab_size;
    kont_arena_t *a = kont_arena_create(32u, kont_model_kv_block_bytes(m));
    kont_engine_t *e = a ? kont_engine_create(backend_name, m, a, 4u, 32u) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 4u, 32u);
    if (!a || !e || !bc) {
        kont_batch_ctx_destroy(bc); kont_engine_destroy(e); kont_arena_destroy(a);
        return 0;
    }
    const char *prev_r = getenv("KONTINUUM_METAL_FUSED_MOE_RMSNORM");
    const char *prev_f = getenv("KONTINUUM_METAL_FUSED_MOE_FFN");
    char prev_rbuf[32] = {0}, prev_fbuf[32] = {0};
    int had_prev_r = 0, had_prev_f = 0;
    if (prev_r) { snprintf(prev_rbuf, sizeof(prev_rbuf), "%s", prev_r); had_prev_r = 1; }
    if (prev_f) { snprintf(prev_fbuf, sizeof(prev_fbuf), "%s", prev_f); had_prev_f = 1; }

    float *l_unfused = (float *)malloc((size_t)4u * V * sizeof(float));
    float *l_fused   = (float *)malloc((size_t)4u * V * sizeof(float));
    int ok = (l_unfused != NULL && l_fused != NULL);
    for (int mode = 0; ok && mode <= 1; ++mode) {
        setenv("KONTINUUM_METAL_FUSED_MOE_RMSNORM", mode ? "1" : "0", 1);
        setenv("KONTINUUM_METAL_FUSED_MOE_FFN",     mode ? "1" : "0", 1);
        kont_seq_t *seqs[4] = {0};
        for (uint32_t b = 0u; ok && b < 4u; ++b) {
            seqs[b] = kont_seq_create(a, 8u);
            if (!seqs[b]) ok = 0;
        }
        for (uint32_t p = 0u; ok && p < 4u; ++p) {
            kont_batch_reset(bc);
            for (uint32_t b = 0u; b < 4u; ++b) {
                int32_t tk = (int32_t)((p * 11u + b * 7u + 3u) % V);
                kont_batch_push(bc, seqs[b], p, tk, NULL);
            }
            int32_t lg = (p == 3u) ? 1 : 0;
            if (kont_engine_batch_exec(e, bc, 1, lg) != 4) ok = 0;
        }
        if (ok) {
            float *dst = mode ? l_fused : l_unfused;
            for (uint32_t b = 0u; b < 4u; ++b) {
                const float *lp = kont_engine_batch_logits_ptr(e, b);
                if (!lp) { ok = 0; break; }
                memcpy(dst + (size_t)b * V, lp, (size_t)V * sizeof(float));
            }
        }
        for (uint32_t b = 0u; b < 4u; ++b) if (seqs[b]) kont_seq_release_all(seqs[b]);
    }
    if (ok && memcmp(l_unfused, l_fused, (size_t)4u * V * sizeof(float)) != 0) ok = 0;

    if (had_prev_r) setenv("KONTINUUM_METAL_FUSED_MOE_RMSNORM", prev_rbuf, 1);
    else unsetenv("KONTINUUM_METAL_FUSED_MOE_RMSNORM");
    if (had_prev_f) setenv("KONTINUUM_METAL_FUSED_MOE_FFN", prev_fbuf, 1);
    else unsetenv("KONTINUUM_METAL_FUSED_MOE_FFN");
    free(l_unfused); free(l_fused);
    kont_batch_ctx_destroy(bc); kont_engine_destroy(e);
    if (kont_arena_live_blocks(a) != 0u) ok = 0;
    kont_arena_destroy(a);
    return ok;
}

static int verify_fused_moe_rmsnorm_all_archs(const char *backend_name) {
    kont_model_t *m_mla = kont_model_create_mla_moe(3u, 128u, 4u, 48u, 32u, 16u, 8u, 2u, 96u, 64u, 128u, 8u, 11201ULL);
    kont_model_t *m_gqa = kont_model_create_gqa_moe(3u, 128u, 4u, 2u, 1u, 8u, 2u, 96u, 64u, 128u, 8u, 11202ULL);
    kont_model_t *m_ssm = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 4u, 32u, 32u, 4u, "SSSA", 8u, 2u, 96u, 64u, 128u, 8u, 11203ULL);
    int ok = (m_mla && m_gqa && m_ssm);
    if (ok) {
        (void)kont_model_set_kv_dtype(m_mla, (int32_t)KONT_DTYPE_Q8_0);
        (void)kont_model_set_kv_dtype(m_gqa, (int32_t)KONT_DTYPE_Q8_0);
        (void)kont_model_set_kv_dtype(m_ssm, (int32_t)KONT_DTYPE_Q8_0);
        (void)kont_model_set_moe_routing_kind(m_mla, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
        (void)kont_model_set_moe_routing_kind(m_gqa, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
        (void)kont_model_set_moe_routing_kind(m_ssm, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
        ok = verify_fused_moe_rmsnorm_arch(backend_name, m_mla) &&
             verify_fused_moe_rmsnorm_arch(backend_name, m_gqa) &&
             verify_fused_moe_rmsnorm_arch(backend_name, m_ssm);
    }
    kont_model_destroy(m_mla);
    kont_model_destroy(m_gqa);
    kont_model_destroy(m_ssm);
    return ok;
}

static int verify_cpu_zero_churn_and_parallel_mla_moe(const char *backend_name) {
    kont_model_t *m = kont_model_create_mla_moe(
        2u, 128u, 4u, 48u, 32u, 16u, 8u, 2u, 96u, 64u, 128u, 8u, 12301ULL);
    if (!m) return 0;
    if (kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0) != 0 ||
        kont_model_set_moe_routing_kind(m, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0) {
        kont_model_destroy(m);
        return 0;
    }

    const uint32_t B = 8u;
    const uint32_t V = m->vocab_size;
    kont_arena_t *a = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    kont_engine_t *e = a ? kont_engine_create(backend_name, m, a, B, 32u) : NULL;
    kont_batch_ctx_t *bc_opt = kont_batch_ctx_create(m, B, 32u);
    kont_batch_ctx_t *bc_base = kont_batch_ctx_create(m, B, 32u);
    float *l_base = (float *)malloc((size_t)B * V * sizeof(float));
    float *l_opt  = (float *)malloc((size_t)B * V * sizeof(float));
    int ok = (a && e && bc_opt && bc_base && l_base && l_opt);

    if (ok && strcmp(backend_name, "cpu") != 0) {
        kont_seq_t *seq = kont_seq_create(a, 8u);
        if (!seq) {
            ok = 0;
        } else {
            for (uint32_t p = 0u; ok && p < 2u; ++p) {
                kont_batch_reset(bc_opt);
                kont_batch_push(bc_opt, seq, p, (int32_t)((p * 5u + 1u) % V), NULL);
                if (kont_engine_batch_exec(e, bc_opt, 1, p == 1u ? 1 : 0) != 1) ok = 0;
            }
            if (kont_batch_ctx_mla_moe_cpu_scratch_bytes(bc_opt) != 0u ||
                kont_batch_ctx_mla_moe_cpu_scratch_reallocs(bc_opt) != 0u) {
                ok = 0;
            }
            (void)kont_seq_release_all(seq);
        }
    } else if (ok) {
        const char *prev_opt = getenv("KONTINUUM_CPU_MLA_MOE_OPT");
        const char *prev_par = getenv("KONTINUUM_CPU_MLA_FORCE_PARALLEL");
        char buf_opt[32] = {0}, buf_par[32] = {0};
        int had_opt = 0, had_par = 0;
        if (prev_opt) { snprintf(buf_opt, sizeof(buf_opt), "%s", prev_opt); had_opt = 1; }
        if (prev_par) { snprintf(buf_par, sizeof(buf_par), "%s", prev_par); had_par = 1; }

        for (int mode = 0; ok && mode <= 1; ++mode) {
            setenv("KONTINUUM_CPU_MLA_MOE_OPT", mode ? "1" : "0", 1);
            setenv("KONTINUUM_CPU_MLA_FORCE_PARALLEL", mode ? "1" : "0", 1);
            kont_batch_ctx_t *bc = mode ? bc_opt : bc_base;
            kont_seq_t *seqs[8] = {0};
            for (uint32_t b = 0u; ok && b < B; ++b) {
                seqs[b] = kont_seq_create(a, 8u);
                if (!seqs[b]) ok = 0;
            }
            for (uint32_t p = 0u; ok && p < 4u; ++p) {
                kont_batch_reset(bc);
                for (uint32_t b = 0u; b < B; ++b) {
                    int32_t tk = (int32_t)((p * 13u + b * 9u + 7u) % V);
                    kont_batch_push(bc, seqs[b], p, tk, NULL);
                }
                if (kont_engine_batch_exec(e, bc, 1, (p == 3u) ? 1 : 0) != (int32_t)B) ok = 0;
            }
            if (ok) {
                float *dst = mode ? l_opt : l_base;
                for (uint32_t b = 0u; b < B; ++b) {
                    const float *lp = kont_engine_batch_logits_ptr(e, b);
                    if (!lp) { ok = 0; break; }
                    memcpy(dst + (size_t)b * V, lp, (size_t)V * sizeof(float));
                }
            }
            for (uint32_t b = 0u; b < B; ++b) if (seqs[b]) (void)kont_seq_release_all(seqs[b]);
        }

        if (ok && memcmp(l_base, l_opt, (size_t)B * V * sizeof(float)) != 0) ok = 0;
        if (ok && (kont_batch_ctx_mla_moe_cpu_scratch_bytes(bc_opt) == 0u ||
                   kont_batch_ctx_mla_moe_cpu_scratch_reallocs(bc_opt) != 1u ||
                   kont_batch_ctx_mla_moe_cpu_scratch_bytes(bc_base) != 0u)) {
            ok = 0;
        }

        if (had_opt) setenv("KONTINUUM_CPU_MLA_MOE_OPT", buf_opt, 1);
        else unsetenv("KONTINUUM_CPU_MLA_MOE_OPT");
        if (had_par) setenv("KONTINUUM_CPU_MLA_FORCE_PARALLEL", buf_par, 1);
        else unsetenv("KONTINUUM_CPU_MLA_FORCE_PARALLEL");
    }

    free(l_base);
    free(l_opt);
    kont_batch_ctx_destroy(bc_opt);
    kont_batch_ctx_destroy(bc_base);
    kont_engine_destroy(e);
    if (a && kont_arena_live_blocks(a) != 0u) ok = 0;
    kont_arena_destroy(a);
    kont_model_destroy(m);
    return ok;
}

static int verify_metal_moe_4sg_arch(const char *backend_name, kont_model_t *m) {
    if (!m) return 0;
    const uint32_t B = 8u;
    const uint32_t V = m->vocab_size;
    kont_arena_t *a = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    kont_engine_t *e = a ? kont_engine_create(backend_name, m, a, B, 32u) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, B, 32u);
    float *l_1sg = (float *)malloc((size_t)B * V * sizeof(float));
    float *l_4sg = (float *)malloc((size_t)B * V * sizeof(float));
    int ok = (a && e && bc && l_1sg && l_4sg);

    const char *prev_4sg = getenv("KONTINUUM_METAL_MOE_4SG");
    const char *prev_ffn = getenv("KONTINUUM_METAL_FUSED_MOE_FFN");
    char buf_4sg[32] = {0}, buf_ffn[32] = {0};
    int had_4sg = 0, had_ffn = 0;
    if (prev_4sg) { snprintf(buf_4sg, sizeof(buf_4sg), "%s", prev_4sg); had_4sg = 1; }
    if (prev_ffn) { snprintf(buf_ffn, sizeof(buf_ffn), "%s", prev_ffn); had_ffn = 1; }

    for (int fused = 0; ok && fused <= 1; ++fused) {
        setenv("KONTINUUM_METAL_FUSED_MOE_FFN", fused ? "1" : "0", 1);
        for (int use4 = 0; ok && use4 <= 1; ++use4) {
            setenv("KONTINUUM_METAL_MOE_4SG", use4 ? "1" : "0", 1);
            kont_seq_t *seqs[8] = {0};
            for (uint32_t b = 0u; ok && b < B; ++b) {
                seqs[b] = kont_seq_create(a, 8u);
                if (!seqs[b]) ok = 0;
            }
            for (uint32_t p = 0u; ok && p < 3u; ++p) {
                kont_batch_reset(bc);
                for (uint32_t b = 0u; b < B; ++b) {
                    int32_t tk = (int32_t)((p * 17u + b * 5u + 3u) % V);
                    kont_batch_push(bc, seqs[b], p, tk, NULL);
                }
                if (kont_engine_batch_exec(e, bc, 1, (p == 2u) ? 1 : 0) != (int32_t)B) ok = 0;
            }
            if (ok) {
                float *dst = use4 ? l_4sg : l_1sg;
                for (uint32_t b = 0u; b < B; ++b) {
                    const float *lp = kont_engine_batch_logits_ptr(e, b);
                    if (!lp) { ok = 0; break; }
                    memcpy(dst + (size_t)b * V, lp, (size_t)V * sizeof(float));
                }
            }
            for (uint32_t b = 0u; b < B; ++b) if (seqs[b]) (void)kont_seq_release_all(seqs[b]);
        }
        if (ok && memcmp(l_1sg, l_4sg, (size_t)B * V * sizeof(float)) != 0) ok = 0;
    }

    if (had_4sg) setenv("KONTINUUM_METAL_MOE_4SG", buf_4sg, 1);
    else unsetenv("KONTINUUM_METAL_MOE_4SG");
    if (had_ffn) setenv("KONTINUUM_METAL_FUSED_MOE_FFN", buf_ffn, 1);
    else unsetenv("KONTINUUM_METAL_FUSED_MOE_FFN");
    free(l_1sg); free(l_4sg);
    kont_batch_ctx_destroy(bc); kont_engine_destroy(e);
    if (a && kont_arena_live_blocks(a) != 0u) ok = 0;
    kont_arena_destroy(a);
    return ok;
}

static int verify_metal_moe_4sg_all_archs(const char *backend_name) {
    if (strcmp(backend_name, "metal") != 0) return 1;
    kont_model_t *m_mla = kont_model_create_mla_moe(2u, 128u, 4u, 48u, 32u, 16u, 8u, 2u, 96u, 64u, 128u, 8u, 12401ULL);
    kont_model_t *m_gqa = kont_model_create_gqa_moe(2u, 128u, 4u, 2u, 1u, 8u, 2u, 96u, 64u, 128u, 8u, 12402ULL);
    kont_model_t *m_ssm = kont_model_create_hybrid_ssm(4u, 128u, 4u, 2u, 1u, 4u, 32u, 32u, 4u, "SSSA", 8u, 2u, 96u, 64u, 128u, 8u, 12403ULL);
    int ok = (m_mla && m_gqa && m_ssm);
    if (ok) {
        (void)kont_model_set_kv_dtype(m_mla, (int32_t)KONT_DTYPE_Q8_0);
        (void)kont_model_set_kv_dtype(m_gqa, (int32_t)KONT_DTYPE_Q8_0);
        (void)kont_model_set_kv_dtype(m_ssm, (int32_t)KONT_DTYPE_Q8_0);
        (void)kont_model_set_moe_routing_kind(m_mla, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
        (void)kont_model_set_moe_routing_kind(m_gqa, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
        (void)kont_model_set_moe_routing_kind(m_ssm, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
        ok = verify_metal_moe_4sg_arch(backend_name, m_mla) &&
             verify_metal_moe_4sg_arch(backend_name, m_gqa) &&
             verify_metal_moe_4sg_arch(backend_name, m_ssm);
    }
    kont_model_destroy(m_mla);
    kont_model_destroy(m_gqa);
    kont_model_destroy(m_ssm);
    return ok;
}

static int verify_cpu_gqa_parallel_0ulp(const char *backend_name) {
    static const int32_t kv_dts[3] = { KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q8_0 };
    const uint32_t B = 8u, H = 128u, V = 64u, n_h = 4u, n_kv = 2u;
    const int is_cpu = (strcmp(backend_name, "cpu") == 0);

    for (int di = 0; di < 3; ++di) {
        kont_model_t *m = kont_model_create(2u, H, n_h, n_kv, 256u, V, 8u, 7731ULL + (uint64_t)di);
        if (!m) return 0;
        (void)kont_model_set_kv_dtype(m, kv_dts[di]);
        kont_arena_t *a = kont_arena_create(64u, kont_model_kv_block_bytes(m));
        kont_engine_t *e = kont_engine_create(backend_name, m, a, B, 32u);
        kont_batch_ctx_t *bc_base = kont_batch_ctx_create(m, B, 32u);
        kont_batch_ctx_t *bc_opt  = kont_batch_ctx_create(m, B, 32u);
        float *l_base = (float *)calloc((size_t)B * V, sizeof(float));
        float *l_opt  = (float *)calloc((size_t)B * V, sizeof(float));
        int ok = (a && e && bc_base && bc_opt && l_base && l_opt);

        if (ok && !is_cpu) {
            kont_seq_t *seqs[8] = {0};
            for (uint32_t b = 0u; ok && b < B; ++b) {
                seqs[b] = kont_seq_create(a, 8u);
                if (!seqs[b]) ok = 0;
            }
            for (uint32_t p = 0u; ok && p < 4u; ++p) {
                kont_batch_reset(bc_opt);
                for (uint32_t b = 0u; b < B; ++b) {
                    kont_batch_push(bc_opt, seqs[b], p, (int32_t)((p * 7u + b * 5u + 1u) % V), NULL);
                }
                if (kont_engine_batch_exec(e, bc_opt, 1, (p == 3u) ? 1 : 0) != (int32_t)B) ok = 0;
            }
            if (ok && kont_batch_ctx_gqa_worker_att_bytes(bc_opt) != 0u) ok = 0;
            for (uint32_t b = 0u; b < B; ++b) if (seqs[b]) (void)kont_seq_release_all(seqs[b]);
        } else if (ok) {
            const char *prev_opt = getenv("KONTINUUM_CPU_GQA_OPT");
            const char *prev_par = getenv("KONTINUUM_CPU_GQA_FORCE_PARALLEL");
            char buf_opt[32] = {0}, buf_par[32] = {0};
            int had_opt = 0, had_par = 0;
            if (prev_opt) { snprintf(buf_opt, sizeof(buf_opt), "%s", prev_opt); had_opt = 1; }
            if (prev_par) { snprintf(buf_par, sizeof(buf_par), "%s", prev_par); had_par = 1; }

            for (int mode = 0; ok && mode <= 1; ++mode) {
                setenv("KONTINUUM_CPU_GQA_OPT", mode ? "1" : "0", 1);
                setenv("KONTINUUM_CPU_GQA_FORCE_PARALLEL", mode ? "1" : "0", 1);
                kont_batch_ctx_t *bc = mode ? bc_opt : bc_base;
                kont_seq_t *seqs[8] = {0};
                for (uint32_t b = 0u; ok && b < B; ++b) {
                    seqs[b] = kont_seq_create(a, 8u);
                    if (!seqs[b]) ok = 0;
                }
                for (uint32_t p = 0u; ok && p < 6u; ++p) {
                    kont_batch_reset(bc);
                    for (uint32_t b = 0u; b < B; ++b) {
                        kont_batch_push(bc, seqs[b], p, (int32_t)((p * 11u + b * 7u + 3u) % V), NULL);
                    }
                    if (kont_engine_batch_exec(e, bc, 1, (p == 5u) ? 1 : 0) != (int32_t)B) ok = 0;
                }
                if (ok) {
                    float *dst = mode ? l_opt : l_base;
                    for (uint32_t b = 0u; b < B; ++b) {
                        const float *lp = kont_engine_batch_logits_ptr(e, b);
                        if (!lp) { ok = 0; break; }
                        memcpy(dst + (size_t)b * V, lp, (size_t)V * sizeof(float));
                    }
                }
                for (uint32_t b = 0u; b < B; ++b) if (seqs[b]) (void)kont_seq_release_all(seqs[b]);
            }

            if (ok && memcmp(l_base, l_opt, (size_t)B * V * sizeof(float)) != 0) ok = 0;
            if (ok && (kont_batch_ctx_gqa_worker_att_bytes(bc_opt) == 0u ||
                       kont_batch_ctx_gqa_worker_att_reallocs(bc_opt) != 1u ||
                       kont_batch_ctx_gqa_worker_att_bytes(bc_base) != 0u)) {
                ok = 0;
            }
            if (had_opt) setenv("KONTINUUM_CPU_GQA_OPT", buf_opt, 1);
            else unsetenv("KONTINUUM_CPU_GQA_OPT");
            if (had_par) setenv("KONTINUUM_CPU_GQA_FORCE_PARALLEL", buf_par, 1);
            else unsetenv("KONTINUUM_CPU_GQA_FORCE_PARALLEL");
        }

        free(l_base); free(l_opt);
        kont_batch_ctx_destroy(bc_base);
        kont_batch_ctx_destroy(bc_opt);
        kont_engine_destroy(e);
        if (a && kont_arena_live_blocks(a) != 0u) ok = 0;
        kont_arena_destroy(a);
        kont_model_destroy(m);
        if (!ok) return 0;
    }
    return 1;
}

int32_t kont_verify_mla_moe_0ulp(const char *backend_name) {
    if (!backend_name) return 0;

    /* 1. Fail-closed checks: 32 !| latent_dim for Q8_0, sparse_topk_blocks == 1, invalid routing_kind. */
    kont_model_t *m_bad = kont_model_create_mla_moe(1u, 64u, 2u, 48u, 16u, 4u, 4u, 2u, 64u, 0u, 64u, 8u, 1u);
    if (!m_bad) return 0;
    int32_t rej_q8    = kont_model_set_kv_dtype(m_bad, (int32_t)KONT_DTYPE_Q8_0);
    int32_t rej_dsa   = kont_model_set_mla_sparse_topk_blocks(m_bad, 1u);
    int32_t rej_route = kont_model_set_moe_routing_kind(m_bad, 99u);
    kont_model_destroy(m_bad);
    if (rej_q8 == 0 || rej_dsa == 0 || rej_route == 0) return 0;

    /* 2. Dense MLA + Softmax Sparse MoE across F32 / F16 / Q8_0 */
    if (!verify_mla_moe_config(backend_name, (int32_t)KONT_DTYPE_F32,  (uint32_t)KONT_MOE_ROUTE_SOFTMAX, 0u, 16u, 1u)) return 0;
    if (!verify_mla_moe_config(backend_name, (int32_t)KONT_DTYPE_F16,  (uint32_t)KONT_MOE_ROUTE_SOFTMAX, 0u, 16u, 2u)) return 0;
    if (!verify_mla_moe_config(backend_name, (int32_t)KONT_DTYPE_Q8_0, (uint32_t)KONT_MOE_ROUTE_SOFTMAX, 0u, 16u, 3u)) return 0;

    /* 3. Dense MLA + Sigmoid + Aux-Free Expert-Bias MoE (Q8_0) */
    if (!verify_mla_moe_config(backend_name, (int32_t)KONT_DTYPE_Q8_0, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS, 0u, 16u, 4u)) return 0;

    /* 4. DSA Sparse-MLA (Top-3 blocks over 6 blocks = 48 tokens) + Sigmoid+Bias MoE (Q8_0) */
    if (!verify_mla_moe_config(backend_name, (int32_t)KONT_DTYPE_Q8_0, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS, 3u, 40u, 5u)) return 0;

    /* 5. Orthogonal GQA + QK-Norm + Sigmoid+Bias Sparse MoE (`KONT_STATE_PAGED_KV`, Q8_0) */
    if (!verify_gqa_qknorm_moe(backend_name, (int32_t)KONT_DTYPE_Q8_0, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS, 6u)) return 0;

    /* 6. Unbounded expert count E=264 (> 256) proving zero hardcoded expert caps */
    if (!verify_unbounded_experts_gt_256(backend_name, 7u)) return 0;

    /* 7. High-rank Split-8 Flash-MLA spill (r_kv=640 > 512) proving zero rank cap */
    if (!verify_high_rank_split8_spill(backend_name, 8u)) return 0;

    /* 8. Cross-layer fused Sparse MoE canonical reduce + next RMSNorm 0-ULP memcmp==0
     *    across MLA+MoE, GQA+MoE, and Hybrid Gated DeltaNet SSM+MoE. */
    if (!verify_fused_moe_rmsnorm_all_archs(backend_name)) return 0;

    /* 9. Zero-churn parallel SIMD CPU MLA/MoE 0-ULP parity (OPT=0 vs OPT=1+parallel,
     *    realloc_count == 1) and zero CPU scratch bytes on GPU backends. */
    if (!verify_cpu_zero_churn_and_parallel_mla_moe(backend_name)) return 0;

    /* 10. Metal 4-simdgroup (128-thread, 8x64) vs 1-simdgroup (8x16) grouped AMX MoE
     *     literal memcmp==0 parity (fused & unfused, full-64 & partial-64 tails)
     *     across MLA+MoE, GQA+MoE, and Hybrid-SSM+MoE. */
    if (!verify_metal_moe_4sg_all_archs(backend_name)) return 0;

    /* 11. Parallel SIMD CPU GQA attention 0-ULP parity across F32/F16/Q8_0 KV,
     *     steady-state realloc_count == 1, and zero worker_att bytes on GPU backends. */
    if (!verify_cpu_gqa_parallel_0ulp(backend_name)) return 0;

    return 1;
}
