/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Hybrid DeltaNet SSM Column-Tiled SIMD CPU & Metal Lineage-GQA Verifiers
 * (extracted from `verify_hybrid_ssm_spec.c`).
 */

#include "kont_internal.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int verify_cpu_ssm_simd_and_scratch_once(uint32_t ssm_dv, uint64_t seed) {
    kont_model_t *m = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u,
        4u, 32u, ssm_dv, 4u, "SSSA",
        0u, 0u, 0u, 0u,
        128u, 16u, seed);
    if (!m) return 0;
    (void)kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0);

    const uint32_t B = 8u;
    const uint32_t max_seq = 128u;
    kont_arena_t *a_ref = kont_arena_create(128u, kont_model_kv_block_bytes(m));
    kont_arena_t *a_par = kont_arena_create(128u, kont_model_kv_block_bytes(m));
    kont_batch_ctx_t *bc_ref = kont_batch_ctx_create(m, 16u, max_seq);
    kont_batch_ctx_t *bc_par = kont_batch_ctx_create(m, 16u, max_seq);
    int ok = (a_ref && a_par && bc_ref && bc_par &&
              kont_batch_ensure_spec_ssm_ring(bc_ref, m, 16u) &&
              kont_batch_ensure_spec_ssm_ring(bc_par, m, 16u));

    /* 2 distinct sequences x 4 consecutive positions each, scrambled across batch rows */
    kont_seq_t *s_ref[2] = { NULL, NULL };
    kont_seq_t *s_par[2] = { NULL, NULL };
    if (ok) {
        for (uint32_t s = 0u; s < 2u; ++s) {
            s_ref[s] = kont_seq_create(a_ref, 16u);
            s_par[s] = kont_seq_create(a_par, 16u);
            if (!s_ref[s] || !s_par[s]) { ok = 0; break; }
        }
    }

    /* Run 8 consecutive 4-token waves (spans block boundaries) checking:
     *   (1) 8-thread SIMD == 1-thread scalar literal `memcmp == 0` on logits & spec ring
     *   (2) Lazy CPU scratch allocates strictly once (`reallocs == 1`) across all waves */
    const size_t ring_bytes = (size_t)B * (size_t)m->ssm_n_layers * (size_t)kont_model_ssm_snapshot_bytes(m);
    for (uint32_t wave = 0u; ok && wave < 8u; ++wave) {
        uint32_t base_pos = wave * 4u;
        kont_batch_reset(bc_ref);
        kont_batch_reset(bc_par);
        bc_ref->spec_ssm_capture = 1;
        bc_par->spec_ssm_capture = 1;
        /* Push scrambled order: (seq1 pos+2, seq0 pos+3, seq1 pos+0, seq0 pos+1, ...) */
        static const uint32_t ord_seq[8] = { 1u, 0u, 1u, 0u, 0u, 1u, 0u, 1u };
        static const uint32_t ord_off[8] = { 2u, 3u, 0u, 1u, 2u, 3u, 0u, 1u };
        for (uint32_t r = 0u; r < B; ++r) {
            uint32_t si = ord_seq[r];
            uint32_t p  = base_pos + ord_off[r];
            int32_t tok = (int32_t)((p * 13u + si * 37u + 5u) % m->vocab_size);
            kont_batch_push(bc_ref, s_ref[si], p, tok, NULL);
            kont_batch_push(bc_par, s_par[si], p, tok, NULL);
        }
        int32_t n1 = kont_cpu_hybrid_ssm_batch_exec_ex(m, bc_ref, 1, 1, 1u, 1);
        int32_t n2 = kont_cpu_hybrid_ssm_batch_exec_ex(m, bc_par, 1, 1, 8u, 0);
        if (n1 != (int32_t)B || n2 != (int32_t)B) { ok = 0; break; }
        if (memcmp(bc_ref->logits, bc_par->logits, (size_t)B * (size_t)m->vocab_size * sizeof(float)) != 0) {
            ok = 0; break;
        }
        if (memcmp(bc_ref->spec_ssm_ring, bc_par->spec_ssm_ring, ring_bytes) != 0) {
            ok = 0; break;
        }
    }
    if (ok) {
        if (kont_batch_ctx_ssm_cpu_scratch_bytes(bc_par) == 0u ||
            kont_batch_ctx_ssm_cpu_scratch_reallocs(bc_par) != 1u) {
            ok = 0;
        }
    }

    for (uint32_t s = 0u; s < 2u; ++s) {
        if (s_ref[s]) (void)kont_seq_release_all(s_ref[s]);
        if (s_par[s]) (void)kont_seq_release_all(s_par[s]);
    }
    if (bc_ref) kont_batch_ctx_destroy(bc_ref);
    if (bc_par) kont_batch_ctx_destroy(bc_par);
    if (a_ref) { if (kont_arena_live_blocks(a_ref) != 0u) ok = 0; kont_arena_destroy(a_ref); }
    if (a_par) { if (kont_arena_live_blocks(a_par) != 0u) ok = 0; kont_arena_destroy(a_par); }
    kont_model_destroy(m);
    return ok;
}

static int set_hybrid_lineage_dag(kont_engine_t *eng, int enable) {
    kont_dag_desc_t d;
    kont_dag_desc_init_default(&d, 1u);
    d.flags = KONT_DAG_DEFAULT_FLAGS | KONT_DAG_REQUIRE_0ULP | KONT_DAG_SCHEME_OWNED;
    if (!enable) d.flags &= ~KONT_DAG_METAL_HYBRID_LINEAGE;
    d.generation = 1u;
    d.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d);
    return kont_engine_install_dag(eng, KONT_REGIME_MIXED, 1, &d);
}

static int verify_metal_hybrid_lineage_gqa_once(uint32_t B, uint32_t n_repos, uint32_t shared_toks) {
    kont_model_t *m = kont_model_create_hybrid_ssm(
        4u, 1024u, 16u, 4u, 1u,
        8u, 64u, 64u, 4u, "SSSA",
        0u, 0u, 0u, 0u,
        256u, 16u, 9101ULL + B);
    if (!m) return 0;
    (void)kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0);

    const uint32_t max_seq = shared_toks + 64u;
    const uint32_t max_blks = (max_seq + 15u) / 16u + 4u;
    kont_arena_t *arena = kont_arena_create(512u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng_s8  = arena ? kont_engine_create("metal", m, arena, B + 16u, max_seq) : NULL;
    kont_engine_t *eng_lin = arena ? kont_engine_create("metal", m, arena, B + 16u, max_seq) : NULL;
    kont_batch_ctx_t *bc   = kont_batch_ctx_create(m, B + 16u, max_seq);
    kont_seq_t *spines[4]  = { NULL, NULL, NULL, NULL };
    kont_seq_t *seqs_s8[16]  = { NULL };
    kont_seq_t *seqs_lin[16] = { NULL };
    float *ref_logits = (float *)malloc((size_t)B * (size_t)m->vocab_size * sizeof(float));
    int ok = (arena && eng_s8 && eng_lin && bc && ref_logits && n_repos <= 4u && B <= 16u);

    /* Prefill distinct repo spines across shared_toks (multiple of 16) */
    for (uint32_t r = 0u; ok && r < n_repos; ++r) {
        spines[r] = kont_seq_create(arena, max_blks);
        if (!spines[r]) { ok = 0; break; }
        for (uint32_t p = 0u; ok && p < shared_toks; p += 16u) {
            uint32_t take = (shared_toks - p < 16u) ? (shared_toks - p) : 16u;
            kont_batch_reset(bc);
            for (uint32_t j = 0u; j < take; ++j) {
                int32_t tok = (int32_t)(((p + j) * 19u + r * 53u + 7u) % m->vocab_size);
                kont_batch_push(bc, spines[r], p + j, tok, NULL);
            }
            if (kont_engine_batch_exec(eng_s8, bc, 1, 0) != (int32_t)take) { ok = 0; break; }
        }
    }

    /* Fork B scrambled children from repo spines and advance private suffixes by 1..5 tokens */
    uint32_t child_pos[16];
    int32_t  child_tok[16];
    for (uint32_t b = 0u; ok && b < B; ++b) {
        uint32_t r = b % n_repos;
        seqs_s8[b]  = kont_seq_fork(spines[r]);
        seqs_lin[b] = kont_seq_fork(spines[r]);
        if (!seqs_s8[b] || !seqs_lin[b]) { ok = 0; break; }
        uint32_t priv = 1u + (b % 5u);
        for (uint32_t k = 0u; ok && k < priv; ++k) {
            int32_t tok = (int32_t)((b * 29u + k * 11u + 3u) % m->vocab_size);
            kont_batch_reset(bc); kont_batch_push(bc, seqs_s8[b],  shared_toks + k, tok, NULL);
            if (kont_engine_batch_exec(eng_s8,  bc, 1, 0) != 1) { ok = 0; break; }
            kont_batch_reset(bc); kont_batch_push(bc, seqs_lin[b], shared_toks + k, tok, NULL);
            if (kont_engine_batch_exec(eng_lin, bc, 1, 0) != 1) { ok = 0; break; }
        }
        child_pos[b] = shared_toks + priv;
        child_tok[b] = (int32_t)((b * 41u + 9u) % m->vocab_size);
    }

    /* Run Split-8 baseline (lineage DAG flag OFF) vs Lineage-GQA (DAG flag ON) */
    if (ok) {
        if (!set_hybrid_lineage_dag(eng_s8, 0)) ok = 0;
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B; ++b) kont_batch_push(bc, seqs_s8[b], child_pos[b], child_tok[b], NULL);
        if (ok && kont_engine_batch_exec(eng_s8, bc, 1, 1) != (int32_t)B) {
            ok = 0;
        } else if (ok) {
            for (uint32_t b = 0u; b < B; ++b) {
                const float *lp = kont_engine_batch_logits_ptr(eng_s8, b);
                if (!lp) { ok = 0; break; }
                memcpy(ref_logits + (size_t)b * m->vocab_size, lp, (size_t)m->vocab_size * sizeof(float));
            }
        }

        if (ok && !set_hybrid_lineage_dag(eng_lin, 1)) ok = 0;
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B; ++b) kont_batch_push(bc, seqs_lin[b], child_pos[b], child_tok[b], NULL);
        if (ok && kont_engine_batch_exec(eng_lin, bc, 1, 1) != (int32_t)B) ok = 0;
        if (ok) {
            for (uint32_t b = 0u; b < B; ++b) {
                const float *lp = kont_engine_batch_logits_ptr(eng_lin, b);
                if (!lp || memcmp(ref_logits + (size_t)b * m->vocab_size, lp, (size_t)m->vocab_size * sizeof(float)) != 0) {
                    ok = 0; break;
                }
            }
            if (kont_engine_lineage_gqa_batches(eng_lin) == 0ULL ||
                kont_engine_lineage_slabs_saved(eng_lin) == 0ULL) {
                ok = 0;
            }
            if (kont_batch_ctx_ssm_cpu_scratch_bytes(bc) != 0u) ok = 0;
        }
    }

    for (uint32_t b = 0u; b < B; ++b) {
        if (seqs_s8[b])  (void)kont_seq_release_all(seqs_s8[b]);
        if (seqs_lin[b]) (void)kont_seq_release_all(seqs_lin[b]);
    }
    for (uint32_t r = 0u; r < n_repos; ++r) {
        if (spines[r]) (void)kont_seq_release_all(spines[r]);
    }
    free(ref_logits);
    if (bc)      kont_batch_ctx_destroy(bc);
    if (eng_s8)  kont_engine_destroy(eng_s8);
    if (eng_lin) kont_engine_destroy(eng_lin);
    if (arena) {
        if (kont_arena_live_blocks(arena) != 0u) ok = 0;
        kont_arena_destroy(arena);
    }
    kont_model_destroy(m);
    return ok;
}

int32_t kont_verify_hybrid_ssm_simd_lineage_0ulp(const char *backend_name) {
    if (!backend_name) return 0;
    if (strcmp(backend_name, "cpu") == 0) {
        /* Test non-multiple-of-8 tail (d_v=36) AND standard power-of-2 (d_v=64) */
        if (!verify_cpu_ssm_simd_and_scratch_once(36u, 7101ULL)) return 0;
        if (!verify_cpu_ssm_simd_and_scratch_once(64u, 7102ULL)) return 0;
        return 1;
    }
    if (strcmp(backend_name, "metal") == 0) {
        /* Test BOTH lineage_cow4 (B=4, 1 repo) and lineage_cow8 (B=8, 2 scrambled repos) */
        if (!verify_metal_hybrid_lineage_gqa_once(4u, 1u, 256u)) return 0;
        if (!verify_metal_hybrid_lineage_gqa_once(8u, 2u, 256u)) return 0;
        return 1;
    }
    return 0;
}

double kont_bench_hybrid_ssm_simd_lineage_ms(const char *backend_name,
                                             int32_t mode,
                                             uint32_t batch_size,
                                             uint32_t shared_ctx,
                                             uint32_t n_iters,
                                             uint64_t *slabs_saved_out) {
    if (slabs_saved_out) *slabs_saved_out = 0ULL;
    if (!backend_name || batch_size == 0u || batch_size > 32u || n_iters == 0u) return -1.0;
    const int is_cpu = (strcmp(backend_name, "cpu") == 0);
    /* Realistic Qwen3-Next Hybrid SSM geometry:
     *   - CPU:   H=512, 8 GQA heads (d=64), 8 SSM heads (64x64), SSSA
     *   - Metal: H=1024, 8 GQA heads (d=128, n_kv=2), 8 SSM heads (64x64), SSSA,
     *            with interleaved multi-repo COW swarms (`n_repos=2..4`) when `B >= 8`. */
    const uint32_t H = is_cpu ? 512u : 1024u;
    const uint32_t n_heads = 8u;
    const uint32_t n_kv = 2u;
    const uint32_t ssm_h = 8u;
    const uint32_t n_repos = (!is_cpu && batch_size >= 16u) ? 4u
                           : ((!is_cpu && batch_size >= 8u) ? 2u : 1u);
    kont_model_t *m = kont_model_create_hybrid_ssm(
        4u, H, n_heads, n_kv, 1u,
        ssm_h, 64u, 64u, 4u, "SSSA",
        0u, 0u, 0u, 0u,
        256u, 16u, 9301ULL);
    if (!m) return -1.0;
    (void)kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0);

    const uint32_t aligned_ctx = (shared_ctx / 16u) * 16u;
    const uint32_t max_seq = aligned_ctx + n_iters + 64u;
    const uint32_t max_blks = (max_seq + 15u) / 16u + 4u;
    const uint32_t arena_blks = n_repos * max_blks + batch_size * ((n_iters + 32u) / 16u + 4u) + 32u;
    kont_arena_t *arena = kont_arena_create(arena_blks, kont_model_kv_block_bytes(m));
    kont_engine_t *eng  = arena ? kont_engine_create(backend_name, m, arena, batch_size + 32u, max_seq) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, batch_size + 32u, max_seq);
    kont_seq_t *spines[4] = { NULL, NULL, NULL, NULL };
    kont_seq_t *seqs[32] = { NULL };
    int ok = (arena && eng && bc);

    for (uint32_t r = 0u; ok && r < n_repos; ++r) {
        spines[r] = kont_seq_create(arena, max_blks);
        if (!spines[r]) { ok = 0; break; }
        for (uint32_t p = 0u; ok && p < aligned_ctx; p += 32u) {
            uint32_t take = (aligned_ctx - p < 32u) ? (aligned_ctx - p) : 32u;
            kont_batch_reset(bc);
            for (uint32_t j = 0u; j < take; ++j) {
                kont_batch_push(bc, spines[r], p + j,
                                (int32_t)(((p + j) * 17u + r * 31u + 3u) % m->vocab_size), NULL);
            }
            if (kont_engine_batch_exec(eng, bc, 1, 0) != (int32_t)take) ok = 0;
        }
    }
    /* Round-robin interleaved arrival order across concurrent repositories/tenants */
    for (uint32_t b = 0u; ok && b < batch_size; ++b) {
        seqs[b] = kont_seq_fork(spines[b % n_repos]);
        if (!seqs[b]) ok = 0;
    }

    double elapsed_ms = -1.0;
    if (ok) {
        if (!is_cpu && !set_hybrid_lineage_dag(eng, (mode != 0))) ok = 0;
        /* 1 warmup step */
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < batch_size; ++b) {
            kont_batch_push(bc, seqs[b], aligned_ctx, (int32_t)((b * 7u + 1u) % m->vocab_size), NULL);
        }
        int32_t wr = !ok ? 0 : (is_cpu
            ? kont_cpu_hybrid_ssm_batch_exec_ex(m, bc, 1, 1, (mode == 0) ? 1u : 0u, (mode == 0) ? 1 : 0)
            : kont_engine_batch_exec(eng, bc, 1, 1));
        if (wr == (int32_t)batch_size) {
            uint64_t saved0 = kont_engine_lineage_slabs_saved(eng);
            struct timespec ts0, ts1;
            clock_gettime(CLOCK_MONOTONIC, &ts0);
            for (uint32_t it = 0u; ok && it < n_iters; ++it) {
                uint32_t pos = aligned_ctx + 1u + it;
                kont_batch_reset(bc);
                for (uint32_t b = 0u; b < batch_size; ++b) {
                    kont_batch_push(bc, seqs[b], pos, (int32_t)((pos * 13u + b * 5u) % m->vocab_size), NULL);
                }
                int32_t ran = is_cpu
                    ? kont_cpu_hybrid_ssm_batch_exec_ex(m, bc, 1, 1, (mode == 0) ? 1u : 0u, (mode == 0) ? 1 : 0)
                    : kont_engine_batch_exec(eng, bc, 1, 1);
                if (ran != (int32_t)batch_size) ok = 0;
            }
            clock_gettime(CLOCK_MONOTONIC, &ts1);
            if (ok) {
                elapsed_ms = (double)(ts1.tv_sec - ts0.tv_sec) * 1000.0 +
                             (double)(ts1.tv_nsec - ts0.tv_nsec) / 1e6;
                if (slabs_saved_out) *slabs_saved_out = kont_engine_lineage_slabs_saved(eng) - saved0;
            }
        }
    }

    for (uint32_t b = 0u; b < batch_size; ++b) {
        if (seqs[b]) (void)kont_seq_release_all(seqs[b]);
    }
    for (uint32_t r = 0u; r < n_repos; ++r) {
        if (spines[r]) (void)kont_seq_release_all(spines[r]);
    }
    if (bc)    kont_batch_ctx_destroy(bc);
    if (eng)   kont_engine_destroy(eng);
    if (arena) kont_arena_destroy(arena);
    kont_model_destroy(m);
    return elapsed_ms;
}
