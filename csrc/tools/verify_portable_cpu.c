/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Standalone Portable POSIX C11 Verification Harness:
 *   - Exercises ADR-0009 6-backend OS/hardware taxonomy & fail-closed isolation.
 *   - Executes 0-ULP CPU SIMD verifiers across all 8 active weight dtypes
 *     (F32, F16, Q4_0, BF16, FP8_E4M3, Q8_0, Q4_K_M, Q6_K) on ARM64 NEON,
 *     x86-64 AVX2/FMA, and forced C11 scalar builds.
 *   - Verifies COW KV tree, speculative COW/tree/batch parity, lineage pool,
 *     Phase P DRAM slab pool reuse, Phase Q COW-dedup two-tier tiering,
 *     async prefetch, Qwen3 QK-RMSNorm, Safetensors/GGUF multi-quant roundtrip,
 *     and the deterministic multi-mode sampler & calibrated logprobs engine.
 */

#if defined(__linux__) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif

#include "kont_abi.h"
#include "kont_container_bounds.h"
#include "kont_dfa.h"
#include "kont_graph_capture.h"
#include "kont_linear_backend.h"
#include "kont_plan_bytecode.h"
#include "kont_provider_plugin.h"
#include "kont_qwen4_engine.h"
#include "kont_qwen4_loader.h"
#include "kont_qwen4_moe.h"
#include "kont_sampler.h"
#include "verify_beyond_polystrata_c11.h"

#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CHECK(cond)                                                            \
    do {                                                                       \
        if (!(cond)) {                                                         \
            fprintf(stderr, "FAIL at %s:%d: %s\n", __FILE__, __LINE__, #cond); \
            return 1;                                                          \
        }                                                                      \
    } while (0)

static int verify_deterministic_sampler(void) {
    /* 1. SplitMix64 uniform generator range & determinism */
    double u1 = kont_sampler_uniform(42ULL, 7u);
    double u2 = kont_sampler_uniform(42ULL, 7u);
    double u3 = kont_sampler_uniform(42ULL, 8u);
    CHECK(u1 >= 0.0 && u1 < 1.0);
    CHECK(memcmp(&u1, &u2, sizeof(double)) == 0);
    CHECK(u1 != u3);

    /* 2. Greedy argmax + exact calibrated log-softmax normalization (V=16) */
    const uint32_t V = 16u;
    float logits[16] = {
        -1.2f, 0.4f, 2.75f, 1.1f, -0.5f, 3.8f, 0.9f, 2.9f,
        -2.0f, 1.5f, 0.0f, 3.1f, -0.3f, 0.2f, 1.8f, -1.0f
    };
    double chosen_lp = 1.0;
    int32_t top_ids[KONT_SAMPLER_MAX_TOP_LOGPROBS];
    double  top_lps[KONT_SAMPLER_MAX_TOP_LOGPROBS];
    int32_t top_cnt = 0;

    int32_t tok = kont_sample_logits_f32(
        logits, V, NULL, NULL, 0u,
        0.0, 1.0, 0, 1.0, 1234ULL, 0u, 16,
        &chosen_lp, top_ids, top_lps, &top_cnt);
    CHECK(tok == 5);
    CHECK(top_cnt == 16);
    CHECK(top_ids[0] == 5);
    CHECK(isfinite(chosen_lp) && chosen_lp <= 0.0);
    CHECK(fabs(chosen_lp - top_lps[0]) < 1e-12);
    double prob_sum = 0.0;
    for (int32_t i = 0; i < top_cnt; ++i) {
        CHECK(isfinite(top_lps[i]) && top_lps[i] <= 0.0);
        if (i > 0) CHECK(top_lps[i - 1] >= top_lps[i]);
        prob_sum += exp(top_lps[i]);
    }
    CHECK(fabs(prob_sum - 1.0) < 1e-6);

    /* 3. Bitset mask enforcement (banned peak +100.0 must never win) & empty-mask fail-closed */
    float masked_logits[16];
    memcpy(masked_logits, logits, sizeof(logits));
    masked_logits[5] = 100.0f;
    kont_bitset_t *bs = kont_bitset_create(V);
    CHECK(bs != NULL);
    kont_bitset_clear_all(bs);
    CHECK(kont_sample_logits_f32(masked_logits, V, bs, NULL, 0u,
                                 0.0, 1.0, 0, 1.0, 1ULL, 0u, 0,
                                 NULL, NULL, NULL, NULL) == -1);
    kont_bitset_allow(bs, 3u);
    kont_bitset_allow(bs, 7u);
    kont_bitset_allow(bs, 11u);
    CHECK(kont_sample_logits_f32(masked_logits, V, bs, NULL, 0u,
                                 0.0, 1.0, 0, 1.0, 1ULL, 0u, 3,
                                 &chosen_lp, top_ids, top_lps, &top_cnt) == 11);
    CHECK(top_cnt == 3);
    for (uint32_t step = 0u; step < 32u; ++step) {
        int32_t st = kont_sample_logits_f32(masked_logits, V, bs, NULL, 0u,
                                            0.9, 0.95, 3, 1.0, 999ULL, step, 0,
                                            NULL, NULL, NULL, NULL);
        CHECK(st == 3 || st == 7 || st == 11);
    }
    kont_bitset_destroy(bs);

    /* 4. Repetition penalty shifts peak logit to runner-up */
    int32_t hist[1] = { 5 };
    int32_t pen_tok = kont_sample_logits_f32(
        logits, V, NULL, hist, 1u,
        0.0, 1.0, 0, 2.0, 0ULL, 0u, 0,
        NULL, NULL, NULL, NULL);
    CHECK(pen_tok == 11);

    /* 5. Stochastic (temperature + top_p + top_k + seed + step) bit-exact determinism */
    double lp_a = 1.0, lp_b = 2.0;
    int32_t ids_a[5], ids_b[5];
    double  lps_a[5], lps_b[5];
    int32_t cnt_a = 0, cnt_b = 0;
    int32_t sa = kont_sample_logits_f32(
        logits, V, NULL, hist, 1u,
        0.8, 0.9, 4, 1.15, 0xCAFEBABEULL, 13u, 5,
        &lp_a, ids_a, lps_a, &cnt_a);
    int32_t sb = kont_sample_logits_f32(
        logits, V, NULL, hist, 1u,
        0.8, 0.9, 4, 1.15, 0xCAFEBABEULL, 13u, 5,
        &lp_b, ids_b, lps_b, &cnt_b);
    CHECK(sa >= 0 && sa < (int32_t)V);
    CHECK(sa == sb);
    CHECK(cnt_a == 5 && cnt_b == 5);
    CHECK(memcmp(&lp_a, &lp_b, sizeof(double)) == 0);
    CHECK(memcmp(ids_a, ids_b, sizeof(ids_a)) == 0);
    CHECK(memcmp(lps_a, lps_b, sizeof(lps_a)) == 0);

    /* 6. ADR-0018: choice_seed bijection, presence/frequency penalties, min_p, logit_bias + DFA mask dominance */
    uint64_t base_s = 0x123456789ABCDEF0ULL;
    CHECK(kont_sampler_choice_seed(base_s, 0u) == base_s);
    uint64_t cseeds[16];
    for (uint32_t k = 0u; k < 16u; ++k) cseeds[k] = kont_sampler_choice_seed(base_s, k);
    for (uint32_t i = 0u; i < 16u; ++i) {
        for (uint32_t j = i + 1u; j < 16u; ++j) CHECK(cseeds[i] != cseeds[j]);
    }
    /* Frequency penalty scales linearly with exact multiplicity: token 5 seen 3x drops below token 11. */
    int32_t fhist[3] = { 5, 5, 5 };
    kont_sampler_cfg_t fcfg;
    memset(&fcfg, 0, sizeof(fcfg));
    fcfg.top_p = 1.0; fcfg.repetition_penalty = 1.0;
    fcfg.frequency_penalty = 0.5; /* 4.0 - 3*0.5 = 2.5 < 3.0 (tok 11) */
    CHECK(kont_sample_logits_ex(logits, V, NULL, fhist, 3u, &fcfg, NULL, NULL, NULL, NULL) == 11);
    fcfg.frequency_penalty = 0.0; fcfg.presence_penalty = 1.5; /* 4.0 - 1.5 = 2.5 < 3.0 */
    CHECK(kont_sample_logits_ex(logits, V, NULL, fhist, 3u, &fcfg, NULL, NULL, NULL, NULL) == 11);
    /* logit_bias boosts allowed token 2 above 5, but CANNOT bypass a forbidden bitset mask! */
    int32_t b_ids[1] = { 2 };
    double  b_vals[1] = { 100.0 };
    kont_sampler_cfg_t bcfg;
    memset(&bcfg, 0, sizeof(bcfg));
    bcfg.top_p = 1.0; bcfg.repetition_penalty = 1.0;
    bcfg.bias_ids = b_ids; bcfg.bias_vals = b_vals; bcfg.bias_len = 1u;
    CHECK(kont_sample_logits_ex(logits, V, NULL, NULL, 0u, &bcfg, NULL, NULL, NULL, NULL) == 2);
    kont_bitset_t *bs2 = kont_bitset_create(V);
    CHECK(bs2 != NULL);
    kont_bitset_clear_all(bs2);
    kont_bitset_allow(bs2, 5u);
    kont_bitset_allow(bs2, 11u);
    CHECK(kont_sample_logits_ex(logits, V, bs2, NULL, 0u, &bcfg, NULL, NULL, NULL, NULL) == 5);
    kont_bitset_destroy(bs2);
    /* min_p = 0.999 prunes all lower-probability tokens -> only argmax token 5 can be sampled. */
    kont_sampler_cfg_t mcfg;
    memset(&mcfg, 0, sizeof(mcfg));
    mcfg.temperature = 1.0; mcfg.top_p = 1.0; mcfg.min_p = 0.999; mcfg.repetition_penalty = 1.0;
    for (uint32_t st = 0u; st < 16u; ++st) {
        mcfg.seed = base_s; mcfg.step = st;
        CHECK(kont_sample_logits_ex(logits, V, NULL, NULL, 0u, &mcfg, NULL, NULL, NULL, NULL) == 5);
    }
    return 0;
}

typedef struct {
    kont_seq_t *root;
    uint32_t    iters;
    int         ok;
} pt_seg_storm_args_t;

static void *pt_seg_storm_worker(void *arg) {
    pt_seg_storm_args_t *st = (pt_seg_storm_args_t *)arg;
    st->ok = 1;
    uint32_t n = kont_seq_block_count(st->root);
    for (uint32_t it = 0u; it < st->iters; ++it) {
        kont_seq_t *c = kont_seq_fork(st->root);
        if (!c || kont_seq_block_count(c) != n || kont_seq_shared_prefix_blocks(c) != n - 1u) {
            st->ok = 0;
            if (c) (void)kont_seq_release_all(c);
            break;
        }
        /* Occasionally COW-split the tail block & append one private block before discarding. */
        if ((it & 7u) == 0u) {
            if (kont_seq_ensure_writable_block(c, n - 1u) < 0 ||
                kont_seq_append_new_block(c) < 0) {
                st->ok = 0;
                (void)kont_seq_release_all(c);
                break;
            }
            /* Tail COW write MUST NOT detach the immutable prefix body! */
            if (kont_seq_shared_prefix_blocks(c) != n - 1u) {
                st->ok = 0;
                (void)kont_seq_release_all(c);
                break;
            }
        }
        (void)kont_seq_release_all(c);
    }
    return NULL;
}

static int verify_persistent_prefix_segment_cow(void) {
    kont_arena_t *a = kont_arena_create(512u, 256u);
    CHECK(a != NULL);
    CHECK(kont_arena_prefix_seg_live(a) == 0ULL);

    /* 1. Multi-level fork chain: root (64 blocks) -> child -> grandchild + mid-block tail COW */
    kont_seq_t *root = kont_seq_create(a, 128u);
    CHECK(root != NULL);
    for (uint32_t i = 0u; i < 64u; ++i) {
        CHECK(kont_seq_append_new_block(root) >= 0);
    }
    CHECK(kont_arena_live_blocks(a) == 64u);
    CHECK(kont_seq_shared_prefix_blocks(root) == 0u);

    kont_seq_t *c1 = kont_seq_fork(root);
    CHECK(c1 != NULL);
    CHECK(kont_seq_shared_prefix_blocks(root) == 63u);
    CHECK(kont_seq_shared_prefix_blocks(c1) == 63u);
    CHECK(kont_seq_prefix_seg_refcount(root) == 2u);
    CHECK(kont_arena_prefix_seg_live(a) == 1ULL);
    CHECK(kont_arena_live_blocks(a) == 64u);
    CHECK(kont_arena_cow_copy_blocks(a) == 0ULL);

    /* Writing tail block 63 COW-splits ONLY 1 slab without detaching [0..62]! */
    int32_t root_tail = kont_seq_block_at(root, 63u);
    int32_t c1_tail = kont_seq_ensure_writable_block(c1, 63u);
    CHECK(c1_tail >= 0 && c1_tail != root_tail);
    CHECK(kont_seq_shared_prefix_blocks(c1) == 63u);
    CHECK(kont_arena_cow_copy_blocks(a) == 1ULL);
    CHECK(kont_seq_append_new_block(c1) >= 0);
    CHECK(kont_seq_append_new_block(c1) >= 0);
    CHECK(kont_seq_block_count(c1) == 66u);

    /* Nested grandchild fork creates seg1 -> parent_seg=seg0 (O(1) chain) */
    kont_seq_t *gc = kont_seq_fork(c1);
    CHECK(gc != NULL);
    CHECK(kont_seq_shared_prefix_blocks(gc) == 65u);
    CHECK(kont_arena_prefix_seg_live(a) == 2ULL);

    /* 2. Partial-prefix rewind with ZERO zombie tail slabs */
    kont_seq_t *rw_exact = kont_seq_fork_prefix(gc, 63u);
    CHECK(rw_exact != NULL && kont_seq_block_count(rw_exact) == 63u);
    CHECK(kont_seq_shared_prefix_blocks(rw_exact) == 63u);

    kont_seq_t *rw_mid = kont_seq_fork_prefix(gc, 40u);
    CHECK(rw_mid != NULL && kont_seq_block_count(rw_mid) == 40u);
    CHECK(kont_seq_shared_prefix_blocks(rw_mid) == 0u);

    /* 3. Historical-block COW write (`blk_idx < prefix_blocks`) cleanly detaches & isolates */
    int32_t orig_b5 = kont_seq_block_at(root, 5u);
    int32_t rw_b5 = kont_seq_ensure_writable_block(rw_exact, 5u);
    CHECK(rw_b5 >= 0 && rw_b5 != orig_b5);
    CHECK(kont_seq_block_at(root, 5u) == orig_b5);
    CHECK(kont_seq_shared_prefix_blocks(rw_exact) == 0u);

    /* Release gc, c1, root -> ONLY rw_mid (40 unique) + rw_exact (63, sharing 39 w/ rw_mid) remain! */
    (void)kont_seq_release_all(gc);
    (void)kont_seq_release_all(c1);
    (void)kont_seq_release_all(root);
    /* Zero zombie slabs from blocks 63..65 (all 3 + root_tail freed immediately)! */
    CHECK(kont_arena_prefix_seg_live(a) == 0ULL);
    CHECK(kont_arena_live_blocks(a) == 64u); /* 63 in rw_exact (1 split at b5) + original b5 held by rw_mid */
    (void)kont_seq_release_all(rw_exact);
    CHECK(kont_arena_live_blocks(a) == 40u); /* ONLY rw_mid's 40 blocks live — ZERO zombie blocks 40..62! */
    (void)kont_seq_release_all(rw_mid);
    CHECK(kont_arena_live_blocks(a) == 0u);
    CHECK(kont_arena_prefix_seg_live(a) == 0ULL);

    /* 4. Multi-thread pthread concurrent O(1) fork/tail-COW/discard storm */
    kont_seq_t *storm_root = kont_seq_create(a, 128u);
    CHECK(storm_root != NULL);
    for (uint32_t i = 0u; i < 64u; ++i) {
        CHECK(kont_seq_append_new_block(storm_root) >= 0);
    }
    /* Freeze once on owner thread before parallel read-only forks from worker threads */
    kont_seq_t *warmup = kont_seq_fork(storm_root);
    CHECK(warmup != NULL);
    (void)kont_seq_release_all(warmup);

    pthread_t ths[4];
    pt_seg_storm_args_t targs[4];
    for (int t = 0; t < 4; ++t) {
        targs[t].root = storm_root;
        targs[t].iters = 250u;
        targs[t].ok = 0;
        CHECK(pthread_create(&ths[t], NULL, pt_seg_storm_worker, &targs[t]) == 0);
    }
    for (int t = 0; t < 4; ++t) {
        pthread_join(ths[t], NULL);
        CHECK(targs[t].ok == 1);
    }
    (void)kont_seq_release_all(storm_root);
    CHECK(kont_arena_live_blocks(a) == 0u);
    CHECK(kont_arena_prefix_seg_live(a) == 0ULL);

    kont_arena_destroy(a);
    return 0;
}

static int verify_bpe_tokenizer_fixes(void) {
    kont_tokenizer_t *tok = kont_tok_create_synthetic_bpe();
    CHECK(tok != NULL);
    CHECK(kont_tok_vocab_size(tok) >= 264u);
    CHECK(kont_tok_eos_id(tok) >= 256);

    /* Non-'<' special tokens ([INST], [/INST], [BOS], [EOS]) & 3-byte <s> MUST be atomic */
    const char *p1 = "<s>[INST]hello[/INST]<|im_end|>";
    int32_t ids[64];
    int32_t n1 = kont_tok_encode_into(tok, p1, strlen(p1), ids, 64);
    CHECK(n1 >= 5);
    CHECK(strcmp(kont_tok_decode_piece(tok, ids[0]), "<s>") == 0);
    CHECK(strcmp(kont_tok_decode_piece(tok, ids[1]), "[INST]") == 0);
    CHECK(strcmp(kont_tok_decode_piece(tok, ids[n1 - 2]), "[/INST]") == 0);
    CHECK(strcmp(kont_tok_decode_piece(tok, ids[n1 - 1]), "<|im_end|>") == 0);

    /* Malformed UTF-8 (overlong 0xC0 0x80, orphan 0x80, truncated 0xE2 0x82) MUST NOT swallow [INST] */
    const unsigned char bad_utf8[] = { 0xC0u, 0x80u, '[', 'I', 'N', 'S', 'T', ']', 0xE2u, 0x82u, '<', 's', '>', 0xF5u };
    int32_t ids2[64];
    int32_t n2 = kont_tok_encode_into(tok, (const char *)bad_utf8, sizeof(bad_utf8), ids2, 64);
    CHECK(n2 >= 6);
    int found_inst = 0, found_bos = 0;
    for (int32_t i = 0; i < n2; ++i) {
        const char *pc = kont_tok_decode_piece(tok, ids2[i]);
        if (strcmp(pc, "[INST]") == 0) found_inst = 1;
        if (strcmp(pc, "<s>") == 0)    found_bos = 1;
    }
    CHECK(found_inst == 1 && found_bos == 1);

    /* Bounded output cap & empty input edge cases */
    int32_t ids3[3] = { -1, -1, -1 };
    CHECK(kont_tok_encode_into(tok, p1, strlen(p1), ids3, 3) == 3);
    CHECK(kont_tok_encode_into(tok, "", 0u, ids3, 3) == 0);
    kont_tok_destroy(tok);
    return 0;
}

static int verify_container_format_security(void) {
    /* 1. Safetensors uint64_t header-length wraparound & 64 MiB DoS cap */
    CHECK(kont_container_check_st_header(0ULL, 1024ULL) == 0);
    CHECK(kont_container_check_st_header(UINT64_MAX, 1024ULL) == 0);
    CHECK(kont_container_check_st_header(UINT64_MAX - 7ULL, 1024ULL) == 0);
    CHECK(kont_container_check_st_header((uint64_t)KONT_ST_MAX_HEADER_BYTES + 1ULL,
                                         (uint64_t)KONT_ST_MAX_HEADER_BYTES + 1024ULL) == 0);
    CHECK(kont_container_check_st_header(64ULL, 71ULL) == 0);
    CHECK(kont_container_check_st_header(64ULL, 72ULL) == 1);

    /* 2. Safetensors index.json shard filename path-traversal rejection */
    CHECK(kont_container_check_st_shard_name("model-00001-of-00004.safetensors") == 1);
    CHECK(kont_container_check_st_shard_name("../etc/passwd.safetensors") == 0);
    CHECK(kont_container_check_st_shard_name("/etc/passwd.safetensors") == 0);
    CHECK(kont_container_check_st_shard_name("sub/model.safetensors") == 0);
    CHECK(kont_container_check_st_shard_name("sub\\model.safetensors") == 0);
    CHECK(kont_container_check_st_shard_name(".hidden.safetensors") == 0);
    CHECK(kont_container_check_st_shard_name("a..b.safetensors") == 0);
    CHECK(kont_container_check_st_shard_name("") == 0);

    /* 3. GGUF strict power-of-2 alignment & cursor wraparound rejection */
    uint64_t aligned = 0ULL;
    CHECK(kont_container_check_gguf_align(100ULL, 3ULL, 4096ULL, &aligned) == 0);
    CHECK(kont_container_check_gguf_align(100ULL, 0ULL, 4096ULL, &aligned) == 0);
    CHECK(kont_container_check_gguf_align(100ULL, 8192ULL, 16384ULL, &aligned) == 0);
    CHECK(kont_container_check_gguf_align(4090ULL, 32ULL, 4095ULL, &aligned) == 0);
    CHECK(kont_container_check_gguf_align(4090ULL, 32ULL, 4096ULL, &aligned) == 1 && aligned == 4096ULL);
    CHECK(kont_container_check_gguf_align(100ULL, 32ULL, 4096ULL, &aligned) == 1 && aligned == 128ULL);
    CHECK(kont_gguf_cursor_can_advance(16u, 64u, UINT64_MAX) == 0);
    CHECK(kont_gguf_cursor_can_advance(16u, 64u, 48ULL) == 1);
    CHECK(kont_gguf_cursor_can_advance(16u, 64u, 49ULL) == 0);
    CHECK(kont_st_validate_tensor_span(0u, 16u, 16u, (SIZE_MAX / 4u) + 1u, 4u) == 0);

    /* 4. Adversarial on-disk .safetensors with wrapped hdr_len = UINT64_MAX - 3 MUST fail closed */
    char bad_st[128];
    snprintf(bad_st, sizeof(bad_st), "/tmp/kont-bad-st-%ld.safetensors", (long)getpid());
    FILE *fp = fopen(bad_st, "wb");
    CHECK(fp != NULL);
    uint64_t evil_hdr = UINT64_MAX - 3ULL;
    uint8_t pad[32];
    memset(pad, 0, sizeof(pad));
    CHECK(fwrite(&evil_hdr, 8u, 1u, fp) == 1u);
    CHECK(fwrite(pad, 1u, sizeof(pad), fp) == sizeof(pad));
    fclose(fp);
    kont_model_t *bad_m = kont_model_load(bad_st, "safetensors", "f32", 16u);
    CHECK(bad_m == NULL);
    remove(bad_st);

    /* 5. Adversarial on-disk .gguf with non-power-of-2 alignment=3 MUST fail closed */
    char bad_gguf[128];
    snprintf(bad_gguf, sizeof(bad_gguf), "/tmp/kont-bad-gguf-%ld.gguf", (long)getpid());
    fp = fopen(bad_gguf, "wb");
    CHECK(fp != NULL);
    uint32_t magic = 0x46554747u, ver = 3u, vtype_u32 = 4u, bad_align = 3u;
    uint64_t tc = 1ULL, kvc = 1ULL;
    const char *ak = "general.alignment";
    uint64_t aklen = (uint64_t)strlen(ak);
    CHECK(fwrite(&magic, 4u, 1u, fp) == 1u && fwrite(&ver, 4u, 1u, fp) == 1u &&
          fwrite(&tc, 8u, 1u, fp) == 1u && fwrite(&kvc, 8u, 1u, fp) == 1u &&
          fwrite(&aklen, 8u, 1u, fp) == 1u && fwrite(ak, 1u, (size_t)aklen, fp) == (size_t)aklen &&
          fwrite(&vtype_u32, 4u, 1u, fp) == 1u && fwrite(&bad_align, 4u, 1u, fp) == 1u &&
          fwrite(pad, 1u, sizeof(pad), fp) == sizeof(pad));
    fclose(fp);
    CHECK(kont_model_load(bad_gguf, "gguf", "auto", 16u) == NULL);
    remove(bad_gguf);
    return 0;
}

static int verify_frontier_loaders_and_tier3_security(void) {
    /* 1. Frontier MXFP4 paired span bounds (rejects inverted, truncated, OOB, non-mult-32) */
    CHECK(kont_container_check_mxfp4_pair(0ULL, 128ULL, 128ULL, 0ULL, 8ULL, 8ULL, 4u, 64u) == 1);
    CHECK(kont_container_check_mxfp4_pair(128ULL, 0ULL, 256ULL, 0ULL, 8ULL, 8ULL, 4u, 64u) == 0);
    CHECK(kont_container_check_mxfp4_pair(64ULL, 192ULL, 128ULL, 0ULL, 8ULL, 8ULL, 4u, 64u) == 0);
    CHECK(kont_container_check_mxfp4_pair(0ULL, 128ULL, 128ULL, 4ULL, 12ULL, 8ULL, 4u, 64u) == 0);
    CHECK(kont_container_check_mxfp4_pair(0ULL, 60ULL, 128ULL, 0ULL, 4ULL, 8ULL, 4u, 30u) == 0);

    /* 2. Frontier 2D FP8 weight_block_size parser (rejects negative, zero, huge, garbage) */
    uint32_t br = 0u, bc = 0u;
    CHECK(kont_container_check_fp8_block_size("{\"quantization_config\":{\"weight_block_size\":[128, 128]}}", &br, &bc) == 1 && br == 128u && bc == 128u);
    CHECK(kont_container_check_fp8_block_size("{\"weight_block_size\":[-1, 64]}", &br, &bc) == 0 && br == 0u && bc == 0u);
    CHECK(kont_container_check_fp8_block_size("{\"weight_block_size\":[0, 64]}", &br, &bc) == 0);
    CHECK(kont_container_check_fp8_block_size("{\"weight_block_size\":[100000, 64]}", &br, &bc) == 0);
    CHECK(kont_container_check_fp8_block_size("{\"weight_block_size\":[64x, 64]}", &br, &bc) == 0);
    CHECK(kont_ceil_div_u32(UINT32_MAX, 64u) == 67108864u);

    /* 3. FIPS 180-4 SHA-256 fast block-aligned path exact NIST vectors ("" & "abc") */
    static const uint8_t nist_empty[32] = {
        0xe3,0xb0,0xc4,0x42,0x98,0xfc,0x1c,0x14,0x9a,0xfb,0xf4,0xc8,0x99,0x6f,0xb9,0x24,
        0x27,0xae,0x41,0xe4,0x64,0x9b,0x93,0x4c,0xa4,0x95,0x99,0x1b,0x78,0x52,0xb8,0x55
    };
    static const uint8_t nist_abc[32] = {
        0xba,0x78,0x16,0xbf,0x8f,0x01,0xcf,0xea,0x41,0x41,0x40,0xde,0x5d,0xae,0x22,0x23,
        0xb0,0x03,0x61,0xa3,0x96,0x17,0x7a,0x9c,0xb4,0x10,0xff,0x61,0xf2,0x00,0x15,0xad
    };
    uint8_t d0[32], d1[32];
    kont_sha256_hash_bytes((const uint8_t *)"", 0u, d0);
    kont_sha256_hash_bytes((const uint8_t *)"abc", 3u, d1);
    CHECK(memcmp(d0, nist_empty, 32u) == 0);
    CHECK(memcmp(d1, nist_abc, 32u) == 0);

    /* 4. Tier-3 keyed parallel persist/hydrate + symlink O_NOFOLLOW & reserved header rejection */
    char dir[160];
    snprintf(dir, sizeof(dir), "/tmp/kont-tier3-sec-%ld", (long)getpid());
    const uint32_t bpb = 4096u, tpb = 16u, n_blks = 6u;
    kont_arena_t *a = kont_arena_create(32u, bpb);
    CHECK(a != NULL);
    kont_disk_store_t *ds = kont_disk_store_create(dir, 1024ULL * 1024ULL, bpb, tpb,
                                                   (uint32_t)KONT_DTYPE_Q8_0, (uint32_t)KONT_STATE_PAGED_KV, 0);
    CHECK(ds != NULL);
    kont_seq_t *seq = kont_seq_create(a, 16u);
    CHECK(seq != NULL);
    uint32_t toks[96];
    for (uint32_t i = 0u; i < 96u; ++i) toks[i] = 100u + i;
    for (uint32_t b = 0u; b < n_blks; ++b) {
        CHECK(kont_seq_append_new_block(seq) >= 0);
    }
    uint8_t keys[6u * 32u];
    CHECK(kont_disk_store_derive_chain_keys(ds, toks, 96u, "sec-dom|audit", keys, 6u) == 6);
    for (uint32_t b = 0u; b < n_blks; ++b) {
        CHECK(kont_disk_store_put_block_keyed(ds, seq, b, keys + (size_t)b * 32u) == 1);
    }
    /* Corrupt reserved header word [28..31] on block 3 -> load must reject & zero-leak trailing [4..5] */
    static const char HEX[17] = "0123456789abcdef";
    char hex3[65], path3[256], hex4[65], path4[256], dummy[256];
    for (uint32_t i = 0u; i < 32u; ++i) {
        hex3[i * 2u] = HEX[(keys[3u * 32u + i] >> 4) & 0xfu];
        hex3[i * 2u + 1u] = HEX[keys[3u * 32u + i] & 0xfu];
        hex4[i * 2u] = HEX[(keys[4u * 32u + i] >> 4) & 0xfu];
        hex4[i * 2u + 1u] = HEX[keys[4u * 32u + i] & 0xfu];
    }
    hex3[64] = '\0'; hex4[64] = '\0';
    snprintf(path3, sizeof(path3), "%s/%c%c/%s.kslab", dir, hex3[0], hex3[1], hex3);
    snprintf(path4, sizeof(path4), "%s/%c%c/%s.kslab", dir, hex4[0], hex4[1], hex4);
    snprintf(dummy, sizeof(dummy), "%s/symlink_target.bin", dir);
    FILE *fp3 = fopen(path3, "r+b");
    CHECK(fp3 != NULL);
    uint8_t one = 1u;
    CHECK(fseek(fp3, 28L, SEEK_SET) == 0 && fwrite(&one, 1u, 1u, fp3) == 1u);
    fclose(fp3);

    /* Load all 6 blocks speculatively: [0..2] succeed, [3] rejects (-2), [4..5] succeed -> assemble keeps 3 & frees 4..5! */
    int32_t bids[6];
    for (uint32_t b = 0u; b < n_blks; ++b) {
        bids[b] = kont_disk_store_load_block_keyed(ds, a, keys + (size_t)b * 32u);
    }
    CHECK(bids[0] >= 0 && bids[1] >= 0 && bids[2] >= 0 && bids[3] == -2 && bids[4] >= 0 && bids[5] >= 0);
    kont_seq_t *assembled = kont_seq_assemble_from_blocks(a, 16u, bids, 6u);
    CHECK(assembled != NULL && kont_seq_block_count(assembled) == 3u);
    (void)kont_seq_release_all(assembled);
    (void)kont_seq_release_all(seq);
    CHECK(kont_arena_live_blocks(a) == 0u);

    /* Symlink O_NOFOLLOW rejection test on block 4 */
    FILE *dfp = fopen(dummy, "wb");
    CHECK(dfp != NULL);
    fclose(dfp);
    CHECK(unlink(path4) == 0);
    CHECK(symlink(dummy, path4) == 0);
    uint64_t cr_before = kont_disk_store_corrupt_rejects(ds);
    CHECK(kont_disk_store_load_block_keyed(ds, a, keys + 4u * 32u) == -2);
    CHECK(kont_disk_store_corrupt_rejects(ds) == cr_before + 1ULL);
    CHECK(kont_arena_live_blocks(a) == 0u);

    kont_disk_store_destroy(ds);
    kont_arena_destroy(a);
    char rm_cmd[256];
    snprintf(rm_cmd, sizeof(rm_cmd), "rm -rf '%s'", dir);
    (void)system(rm_cmd);
    return 0;
}

typedef struct {
    kont_dfa_t             *dfa;
    const kont_tokenizer_t *tok;
    uint32_t                vocab_size;
    uint32_t                n_states;
    uint32_t                tid;
    kont_bitset_t         **out_ptrs;
} dfa_cas_worker_arg_t;

static void *dfa_cas_race_worker(void *arg) {
    dfa_cas_worker_arg_t *w = (dfa_cas_worker_arg_t *)arg;
    for (uint32_t s = 0u; s < w->n_states; ++s) {
        uint32_t st = (s + w->tid * 3u) % w->n_states;
        w->out_ptrs[st] = kont_dfa_get_state_mask(w->dfa, w->tok, w->vocab_size, (int32_t)st);
    }
    return NULL;
}

static int verify_dfa_lockfree_cas_and_security(void) {
    /* 1. Fail-closed state count cap (`KONT_DFA_MAX_STATES = 65536`). */
    CHECK(kont_dfa_create(0u, 0) == NULL);
    CHECK(kont_dfa_create(KONT_DFA_MAX_STATES + 1u, 0) == NULL);
    CHECK(kont_dfa_create(4u, 4) == NULL);

    /* 2. Build a real BPE tokenizer with EOS=2 and non-EOS special token=3 ("<|sys|>"). */
    char tpath[256];
    snprintf(tpath, sizeof(tpath), "/tmp/kont-dfa-cas-tok-%ld.json", (long)getpid());
    FILE *tf = fopen(tpath, "wb");
    CHECK(tf != NULL);
    fprintf(tf,
        "{\"added_tokens\":["
        "{\"id\":2,\"content\":\"<|im_end|>\",\"special\":true},"
        "{\"id\":3,\"content\":\"<|sys|>\",\"special\":true}],"
        "\"model\":{\"type\":\"BPE\",\"vocab\":{"
        "\"a\":0,\"b\":1,\"<|im_end|>\":2,\"<|sys|>\":3,\"ab\":4,\"<\":5,\"c\":6,\"d\":7"
        "},\"merges\":[]}}");
    fclose(tf);
    kont_tokenizer_t *tok = kont_tok_load(tpath);
    remove(tpath);
    CHECK(tok != NULL);
    CHECK(kont_tok_eos_id(tok) == 2);

    /* 3. Verify non-EOS special token (id=3, starts with '<') is rejected by BOTH
     *    `kont_dfa_step_token` and `kont_dfa_get_state_mask`, whereas normal token '<' (id=5) is allowed! */
    const uint32_t NST = 16u;
    const uint32_t V   = 8u;
    kont_dfa_t *dfa = kont_dfa_create(NST, 0);
    CHECK(dfa != NULL);
    for (uint32_t s = 0u; s < NST; ++s) {
        kont_dfa_set_trans(dfa, (int32_t)s, (uint32_t)'<', (int32_t)((s + 1u) % NST));
        kont_dfa_set_trans_range(dfa, (int32_t)s, (uint32_t)'a', (uint32_t)'z', (int32_t)((s + 1u) % NST));
        kont_dfa_set_trans(dfa, (int32_t)s, (uint32_t)'|', (int32_t)((s + 1u) % NST));
        kont_dfa_set_trans(dfa, (int32_t)s, (uint32_t)'>', (int32_t)((s + 1u) % NST));
        if ((s & 1u) == 0u) kont_dfa_set_accept(dfa, (int32_t)s, 1);
    }
    CHECK(kont_dfa_step_token(dfa, tok, 0, 5) == 1);  /* normal '<' allowed */
    CHECK(kont_dfa_step_token(dfa, tok, 0, 3) == -1); /* non-EOS special '<|sys|>' rejected! */
    CHECK(kont_dfa_step_token(dfa, tok, 0, 2) == 0);  /* EOS allowed on accepting state 0 */
    CHECK(kont_dfa_step_token(dfa, tok, 1, 2) == -1); /* EOS rejected on non-accepting state 1 */

    /* 4. Multi-threaded 4-thread lock-free CAS compilation across all 16 cold states:
     *    every thread MUST observe the exact same canonical pointer per state, exact
     *    cached_masks == NST, and exact step_token <-> get_state_mask equivalence! */
    pthread_t ths[4];
    dfa_cas_worker_arg_t args[4];
    kont_bitset_t *ptrs[4][16];
    memset(ptrs, 0, sizeof(ptrs));
    for (uint32_t t = 0u; t < 4u; ++t) {
        args[t].dfa = dfa;
        args[t].tok = tok;
        args[t].vocab_size = V;
        args[t].n_states = NST;
        args[t].tid = t;
        args[t].out_ptrs = ptrs[t];
        CHECK(pthread_create(&ths[t], NULL, dfa_cas_race_worker, &args[t]) == 0);
    }
    for (uint32_t t = 0u; t < 4u; ++t) CHECK(pthread_join(ths[t], NULL) == 0);
    CHECK(kont_dfa_cached_masks(dfa) == NST);
    CHECK(kont_dfa_vocab_size(dfa) == V);
    for (uint32_t s = 0u; s < NST; ++s) {
        CHECK(ptrs[0][s] != NULL);
        for (uint32_t t = 1u; t < 4u; ++t) {
            CHECK(ptrs[t][s] == ptrs[0][s]);
        }
        for (uint32_t id = 0u; id < V; ++id) {
            int allowed = kont_bitset_allows(ptrs[0][s], (int32_t)id);
            int stepped = (kont_dfa_step_token(dfa, tok, (int32_t)s, (int32_t)id) >= 0) ? 1 : 0;
            CHECK(allowed == stepped);
        }
    }

    /* 5. Fail-closed vocab_size mismatch rejection (both cache hit and cold path). */
    CHECK(kont_dfa_get_state_mask(dfa, tok, V + 8u, 0) == NULL);
    CHECK(kont_dfa_get_state_mask(dfa, tok, V - 1u, 0) == NULL);

    kont_dfa_destroy(dfa);
    kont_tok_destroy(tok);
    return 0;
}

int main(void) {
    const char *os   = kont_host_os_name();
    const char *arch = kont_host_arch_name();
    const char *isa  = kont_cpu_simd_isa_name();
    uint32_t threads = kont_cpu_pool_thread_count();

    printf("[PORTABLE-CPU-VERIFY] os=%s arch=%s simd_isa=%s pool_threads=%u device=\"%s\"\n",
           os, arch, isa, threads, kont_backend_device_name("cpu"));

    /* 1. ADR-0009 POSIX 6-backend hardware taxonomy */
    CHECK(strcmp(os, "linux") == 0 || strcmp(os, "darwin") == 0);
    CHECK(threads >= 1u);
    CHECK(kont_backend_count() == 6u);
    CHECK(kont_backend_parse("ascend") == KONT_BACKEND_ASCEND);
    CHECK(kont_backend_parse("cann") == KONT_BACKEND_ASCEND);
    CHECK(kont_backend_parse("npu") == KONT_BACKEND_ASCEND);
    CHECK(strcmp(kont_backend_name_of(KONT_BACKEND_ASCEND), "ascend") == 0);
    CHECK(strcmp(kont_backend_vendor("ascend"), "Huawei") == 0);
    CHECK(strcmp(kont_backend_runtime_api("ascend"), "CANN/AscendCL") == 0);
    CHECK(kont_backend_device_class("ascend") == (int32_t)KONT_DEVICE_CLASS_NPU);
    CHECK(kont_backend_os_mask("ascend") == (uint32_t)KONT_OS_LINUX);
    CHECK(strcmp(kont_backend_vendor("cuda"), "NVIDIA") == 0);
    CHECK(kont_backend_os_mask("cuda") == (uint32_t)KONT_OS_LINUX);
    CHECK(strcmp(kont_backend_vendor("rocm"), "AMD") == 0);
    CHECK(kont_backend_os_mask("rocm") == (uint32_t)KONT_OS_LINUX);
    CHECK(strcmp(kont_backend_vendor("vulkan"), "Khronos") == 0);
    CHECK(strcmp(kont_backend_runtime_api("vulkan"), "Vulkan Compute") == 0);
    CHECK(kont_backend_device_class("vulkan") == (int32_t)KONT_DEVICE_CLASS_UNIFIED_GPU);
    CHECK(kont_backend_os_mask("vulkan") == (uint32_t)KONT_OS_LINUX);
    CHECK(strcmp(kont_backend_vendor("metal"), "Apple") == 0);
    CHECK(kont_backend_os_mask("metal") == (uint32_t)KONT_OS_DARWIN);
    CHECK(kont_backend_os_mask("cpu") == (uint32_t)KONT_OS_POSIX);

    /* Portable CPU-only build MUST fail closed on all 5 unavailable accelerators */
    CHECK(kont_backend_available("cpu") == 1);
    CHECK(kont_backend_available("metal") == 0);
    CHECK(kont_backend_available("cuda") == 0);
    CHECK(kont_backend_available("ascend") == 0);
    CHECK(kont_backend_available("rocm") == 0);
    CHECK(kont_backend_available("vulkan") == 0);

    /* 2. All 9 active CPU 0-ULP GEMM weight dtypes (incl. Q4_K_M / Q6_K block=256 & OCP MXFP4) */
    const int32_t all_dts[] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0, KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K,
        KONT_DTYPE_MXFP4, KONT_DTYPE_PTQ1_0
    };
    const uint32_t batches[] = { 1u, 4u, 8u };
    for (size_t di = 0u; di < sizeof(all_dts) / sizeof(all_dts[0]); ++di) {
        for (size_t bi = 0u; bi < sizeof(batches) / sizeof(batches[0]); ++bi) {
            CHECK(kont_backend_verify_0ulp("cpu", KONT_OP_GEMM, all_dts[di], 256u, batches[bi]) == 1);
        }
    }
    CHECK(kont_verify_cpu_simd_q4_parity(64u, 4u) == 1);
    CHECK(kont_verify_cpu_simd_q4_parity(896u, 8u) == 1);

    /* 3. F32 RMSNorm / GEMM 0-ULP, COW KV tree, & Speculative CPU parity across F32/F16/Q4_0/Q8_0 */
    CHECK(kont_verify_batch_invariance_f32(512u, 16u) == 1);
    CHECK(kont_verify_batch_gemm_invariance_f32(64u, 16u) == 1);
    CHECK(kont_verify_cow_tree_decode(2u, 64u, 64u) == 1);
    CHECK(kont_verify_partial_block_cow_isolation() == 1);

    const int32_t spec_dts[] = { KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0, KONT_DTYPE_Q8_0 };
    for (size_t i = 0u; i < sizeof(spec_dts) / sizeof(spec_dts[0]); ++i) {
        CHECK(kont_verify_speculative_cow_parity("cpu", spec_dts[i]) == 1);
        CHECK(kont_verify_speculative_tree_cow_parity("cpu", spec_dts[i]) == 1);
        CHECK(kont_verify_coalesced_spec_batch_parity("cpu", spec_dts[i]) == 1);
        CHECK(kont_verify_spec_coexec_dfa_sampling_0ulp("cpu", spec_dts[i]) == 1);
    }

    /* 4. Lineage pool, selective logits, dual-slot overlap, adaptive chunking */
    CHECK(kont_verify_lineage_pool_isolation_and_0ulp("cpu") == 1);
    CHECK(kont_verify_selective_logits_0ulp("cpu") == 1);
    CHECK(kont_verify_dual_slot_logits_overlap_0ulp("cpu") == 1);
    CHECK(kont_verify_adaptive_chunk_0ulp_and_lazy_scratch("cpu") == 1);

    /* 5. Phase P DRAM slab pool reuse, Phase Q COW DRAM dedup, Stage 3A sliced KV tiering & async prefetch */
    CHECK(kont_verify_dram_pool_reuse_0ulp(16u, 4096u, 4u) == 1);
    CHECK(kont_verify_cow_dram_dedup_0ulp(4u, 4u, 2u, 4096u, 3u) == 1);
    CHECK(kont_verify_sliced_kv_tiering_0ulp(4u, 11u, 3u, 4096u, 4u) == 1);
    CHECK(kont_verify_two_tier_offload_0ulp("cpu") == 1);
    CHECK(kont_verify_async_prefetch_0ulp("cpu") == 1);

    /* 6. Multi-Arch Qwen3 QK-RMSNorm, Llama-3 & Orthogonal Q8_0 KV parity + Safetensors & GGUF roundtrip */
    CHECK(kont_verify_qwen3_qk_norm_parity("cpu") == 1);
    CHECK(kont_verify_multiarch_qwen3_llama3_0ulp("cpu") == 1);
    CHECK(kont_verify_kv_quant_0ulp("cpu") == 1);
    CHECK(kont_verify_tier3_disk_kv_0ulp("cpu") == 1);
    CHECK(kont_verify_mla_moe_0ulp("cpu") == 1);
    CHECK(kont_verify_mla_moe_gguf_0ulp("cpu") == 1);
    CHECK(kont_verify_hybrid_ssm_0ulp("cpu") == 1);
    CHECK(kont_verify_hybrid_ssm_gguf_0ulp("cpu") == 1);
    CHECK(kont_verify_hybrid_ssm_spec_0ulp("cpu") == 1);
    CHECK(kont_verify_hybrid_ssm_safetensors_0ulp("cpu") == 1);
    CHECK(kont_verify_mxfp4_e2e_0ulp("cpu") == 1);
    CHECK(kont_verify_hybrid_ssm_simd_lineage_0ulp("cpu") == 1);
    CHECK(kont_verify_mixed_precision_frontier_0ulp("cpu") == 1);
    CHECK(kont_verify_cpu_simd_frontier_0ulp() == 1);
    CHECK(kont_verify_frontier_metal_fusion_0ulp() == 1);
    CHECK(kont_verify_graph_capture_cache_c11() == 1);
    CHECK(kont_verify_looped_ptq1_0ulp("cpu") == 1);
    char tmp_path[128];
    snprintf(tmp_path, sizeof(tmp_path), "/tmp/kont-portable-st-%ld.safetensors", (long)getpid());
    CHECK(kont_verify_safetensors_roundtrip(tmp_path) == 1);
    remove(tmp_path);

    const int32_t gguf_dts[] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K,
        KONT_DTYPE_MXFP4, KONT_DTYPE_PTQ1_0
    };
    for (size_t gi = 0u; gi < sizeof(gguf_dts) / sizeof(gguf_dts[0]); ++gi) {
        snprintf(tmp_path, sizeof(tmp_path), "/tmp/kont-portable-gguf-%ld-%zu.gguf", (long)getpid(), gi);
        CHECK(kont_verify_gguf_roundtrip(tmp_path, gguf_dts[gi]) == 1);
        remove(tmp_path);
    }

    /* 7. Deterministic multi-mode sampler, calibrated logprobs, O(1) prefix-segment COW, BPE & container safety */
    CHECK(verify_deterministic_sampler() == 0);
    CHECK(verify_persistent_prefix_segment_cow() == 0);
    CHECK(verify_bpe_tokenizer_fixes() == 0);
    CHECK(verify_container_format_security() == 0);
    CHECK(verify_frontier_loaders_and_tier3_security() == 0);
    CHECK(verify_dfa_lockfree_cas_and_security() == 0);

    /* 8. Route 2 & Stage III/XIII-1: Unbounded Scheme Plan Bytecode, Cross-Backend Slicing & Provider ABI */
    CHECK(kont_plan_bytecode_self_test() == 1);
    CHECK(kont_verify_layer_slice_backend_0ulp("cpu", 4u, 2u, 0u) == 1);
    CHECK(kont_verify_layer_slice_backend_0ulp("cpu", 4u, 2u, 1u) == 1);
    CHECK(kont_verify_layer_slice_backend_0ulp("cpu", 4u, 2u, 2u) == 1);
    CHECK(kont_linear_backend_self_test() == 1);
    CHECK(kont_attn_provider_self_test() == 1);
    CHECK(kont_provider_plugin_self_test(getenv("KONTINUUM_REF_PROVIDER_PLUGIN_SO")) == 1);
    CHECK(verify_beyond_polystrata_levers_c11() == 0);
    extern int32_t kont_verify_spec_frontier_0ulp(const char *backend_name);
    extern int32_t kont_verify_spec_frontier_step2_0ulp(const char *backend_name);
    extern int32_t kont_verify_spec_frontier_step3_q8_tree_0ulp(const char *backend_name);
    CHECK(kont_verify_spec_frontier_0ulp("cpu") == 1);
    CHECK(kont_verify_spec_frontier_step2_0ulp("cpu") == 1);
    CHECK(kont_verify_spec_frontier_step3_q8_tree_0ulp("cpu") == 1);
    CHECK(kont_verify_qwen4_moe_primitives_0ulp() == 1);
    CHECK(kont_verify_qwen4_moe_e2e_0ulp() == 1);
    char q4_tmp_dir[128], q4_main_dir[128], q4_sub_dir[128];
    snprintf(q4_tmp_dir, sizeof(q4_tmp_dir), "/tmp/kont-qwen4-loader-%ld", (long)getpid());
    CHECK(kont_verify_qwen4_moe_loader_0ulp(q4_tmp_dir) == 1);
    snprintf(q4_main_dir, sizeof(q4_main_dir), "/tmp/kont-qwen4-main-%ld", (long)getpid());
    CHECK(kont_verify_qwen4_moe_main_engine_0ulp(q4_main_dir) == 1);
    snprintf(q4_sub_dir, sizeof(q4_sub_dir), "/tmp/kont-qwen4-sub-%ld", (long)getpid());
    CHECK(kont_verify_qwen4_moe_engine_submit_0ulp(q4_sub_dir, "cpu") == 1);

    printf("PORTABLE_CPU_VERIFY_ALL_OK (isa=%s threads=%u dtypes=10/10 gguf=9/9 mxfp4=ok looped_ptq1=ok sampler=ok pt_seg_cow=ok bpe_tok=ok containers=ok tier3_frontier=ok dfa_cas_frontier=ok plan_bytecode=ok layer4_attn_prov=ok provider_plugins=ok moe_strata_lookahead=ok spec_tree_0ulp=ok spec_frontier_s4_0ulp=ok spec_frontier_step2_0ulp=ok spec_frontier_step3_q8_tree_0ulp=ok qwen4_moe_primitives=ok qwen4_moe_e2e=ok qwen4_moe_loader=ok qwen4_moe_main_engine=ok qwen4_moe_engine_submit=ok)\n", isa, threads);
    return 0;
}
