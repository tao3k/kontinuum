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
#include "kont_sampler.h"

#include <math.h>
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
        KONT_DTYPE_MXFP4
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
    char tmp_path[128];
    snprintf(tmp_path, sizeof(tmp_path), "/tmp/kont-portable-st-%ld.safetensors", (long)getpid());
    CHECK(kont_verify_safetensors_roundtrip(tmp_path) == 1);
    remove(tmp_path);

    const int32_t gguf_dts[] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K,
        KONT_DTYPE_MXFP4
    };
    for (size_t gi = 0u; gi < sizeof(gguf_dts) / sizeof(gguf_dts[0]); ++gi) {
        snprintf(tmp_path, sizeof(tmp_path), "/tmp/kont-portable-gguf-%ld-%zu.gguf", (long)getpid(), gi);
        CHECK(kont_verify_gguf_roundtrip(tmp_path, gguf_dts[gi]) == 1);
        remove(tmp_path);
    }

    /* 7. Deterministic multi-mode sampler & calibrated logprobs */
    CHECK(verify_deterministic_sampler() == 0);

    printf("PORTABLE_CPU_VERIFY_ALL_OK (isa=%s threads=%u dtypes=9/9 gguf=8/8 mxfp4=ok sampler=ok)\n", isa, threads);
    return 0;
}
