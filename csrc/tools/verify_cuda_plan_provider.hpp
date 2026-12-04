/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Route 2 CUDA CI Suite: Scheme Plan Bytecode Execution + Layer-4 Bare-Pointer
 * External Linear (cuBLASLt/CUTLASS) & Attention (FlashInfer) Provider Custody.
 * Enforces Stop-Loss #2: ZERO new naive handwritten CUDA compute kernels!
 */

#ifndef KONT_VERIFY_CUDA_PLAN_PROVIDER_HPP
#define KONT_VERIFY_CUDA_PLAN_PROVIDER_HPP

#include "kont_linear_backend.h"
#include "kont_plan_bytecode.h"
#include "kont_provider_plugin.h"
#include <cstdlib>

static uint64_t g_ci_cutlass_calls    = 0ULL;
static uint64_t g_ci_flashinfer_calls = 0ULL;

static int32_t ci_cuda_ext_avail(void) { return 1; }

static int32_t ci_cuda_cutlass_gemm(const kont_linear_gemm_desc_t *desc) {
    if (!desc || !desc->buf_a || !desc->buf_w || !desc->buf_c || desc->N == 0u || desc->K == 0u) return -1;
    g_ci_cutlass_calls++;
    /* Return 0 to let the host-emulated reference compute exact values while proving
     * bare-device-pointer hook interception and strict Audit0ULP fail-closed gating. */
    return 0;
}

static int32_t ci_cuda_flashinfer_attn(const kont_attn_provider_desc_t *desc) {
    if (!desc || !desc->q_buf || !desc->kv_slab_buf || !desc->out_buf || desc->n_heads == 0u) return -1;
    g_ci_flashinfer_calls++;
    return 0;
}

static inline uint32_t ci_pack_w0(uint16_t op, uint8_t sa, uint8_t sb) {
    return (uint32_t)op | ((uint32_t)sa << 16u) | ((uint32_t)sb << 24u);
}

static inline uint32_t ci_pack_w1(uint8_t dst, uint8_t fl, uint16_t layer) {
    return (uint32_t)dst | ((uint32_t)fl << 8u) | ((uint32_t)layer << 16u);
}

static int verify_cuda_plan_bytecode_and_layer4_providers(void) {
    /* 1. Layer-4 Linear & Attention builtin selector custody (CUTLASS / FlashInfer / Audit0ULP) */
    CHECK(kont_plan_bytecode_self_test() == 1);
    CHECK(kont_attn_provider_self_test() == 1);
    const kont_linear_ops_t *cut = kont_linear_select(
        KONT_BACKEND_CUDA, KONT_LINEAR_MODE_FAST_COMMODITY, KONT_DTYPE_FP8_E4M3, NULL);
    CHECK(cut != NULL && std::strcmp(cut->name, "cuda-cutlass-bareptr") == 0);
    CHECK(kont_linear_select(KONT_BACKEND_CUDA, KONT_LINEAR_MODE_AUDIT_0ULP, KONT_DTYPE_FP8_E4M3, "cuda-cutlass-bareptr") == NULL);

    const kont_attn_provider_ops_t *fi = kont_attn_select(
        KONT_BACKEND_CUDA, KONT_LINEAR_MODE_FAST_COMMODITY, KONT_ATTN_KIND_BIT_GQA, KONT_DTYPE_Q8_0, NULL);
    const kont_attn_provider_ops_t *a0 = kont_attn_select(
        KONT_BACKEND_CUDA, KONT_LINEAR_MODE_AUDIT_0ULP, KONT_ATTN_KIND_BIT_GQA, KONT_DTYPE_Q8_0, NULL);
    CHECK(fi != NULL && std::strcmp(fi->name, "cuda-flashinfer-bareptr") == 0);
    CHECK(a0 != NULL && std::strcmp(a0->name, "cuda-0ulp-native") == 0 && a0->supports_audit_0ulp == 1);
    CHECK(kont_attn_select(KONT_BACKEND_CUDA, KONT_LINEAR_MODE_AUDIT_0ULP,
                           KONT_ATTN_KIND_BIT_GQA, KONT_DTYPE_Q8_0, "cuda-flashinfer-bareptr") == NULL);

    /* 2. Build 2-layer GQA model & compare baseline vs Scheme Plan Bytecode (memcmp == 0!) */
    kont_model_t *m = kont_model_create(2u, 128u, 4u, 2u, 256u, 64u, 8u, 7771ULL);
    CHECK(m != NULL);
    kont_arena_t *a = kont_arena_create(32u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng = a ? kont_engine_create("cuda", m, a, 4u, 32u) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 4u, 32u);
    CHECK(a && eng && bc);

    kont_seq_t *s_base = kont_seq_create(a, 4u);
    kont_seq_t *s_plan = kont_seq_create(a, 4u);
    CHECK(s_base && s_plan);
    kont_batch_reset(bc); kont_batch_push(bc, s_base, 0u, 7, NULL);
    CHECK(kont_engine_batch_exec(eng, bc, 1, 1) == 1);
    const float *lp_base = kont_engine_batch_logits_ptr(eng, 0u);
    CHECK(lp_base != NULL);
    std::vector<float> ref_logits(lp_base, lp_base + m->vocab_size);

    /* Construct unrolled 2-layer Scheme Plan Bytecode (`2 * 8 = 16` ops) with canonical digest */
    std::vector<kont_plan_op_t> ops;
    for (uint16_t l = 0u; l < 2u; ++l) {
        const uint8_t f0 = (uint8_t)KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;
        const uint8_t fi_ok = (uint8_t)(KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK | KONT_PLAN_OP_FLAG_ALLOW_INPLACE);
        ops.push_back({ KONT_PLAN_OP_RMSNORM_ATT,      KONT_SCRATCH_X,  KONT_SCRATCH_NONE, KONT_SCRATCH_XB,  f0,    l, 0u, 0u });
        ops.push_back({ KONT_PLAN_OP_QKV_PROJ,         KONT_SCRATCH_XB, KONT_SCRATCH_NONE, KONT_SCRATCH_Q,   f0,    l, 0u, 0u });
        ops.push_back({ KONT_PLAN_OP_ROPE_SCATTER,     KONT_SCRATCH_Q,  KONT_SCRATCH_K,    KONT_SCRATCH_KV_CACHE, f0, l, 0u, 0u });
        ops.push_back({ KONT_PLAN_OP_GQA_ATTN,         KONT_SCRATCH_Q,  KONT_SCRATCH_KV_CACHE, KONT_SCRATCH_XB, f0, l, 0u, 0u });
        ops.push_back({ KONT_PLAN_OP_O_PROJ,           KONT_SCRATCH_XB, KONT_SCRATCH_NONE, KONT_SCRATCH_XB2, f0,    l, 0u, 0u });
        ops.push_back({ KONT_PLAN_OP_RESIDUAL_RMS_FFN, KONT_SCRATCH_X,  KONT_SCRATCH_XB2,  KONT_SCRATCH_XB,  f0,    l, 0u, 0u });
        ops.push_back({ KONT_PLAN_OP_DENSE_SWIGLU_FFN, KONT_SCRATCH_XB, KONT_SCRATCH_NONE, KONT_SCRATCH_XB2, f0,    l, 0u, 0u });
        ops.push_back({ KONT_PLAN_OP_RESIDUAL_ADD,     KONT_SCRATCH_X,  KONT_SCRATCH_XB2,  KONT_SCRATCH_X,   fi_ok, l, 0u, 0u });
    }
    kont_plan_program_t tmp_prog;
    std::memset(&tmp_prog, 0, sizeof(tmp_prog));
    tmp_prog.magic = KONT_PLAN_MAGIC; tmp_prog.version = KONT_PLAN_VERSION;
    tmp_prog.op_count = (uint32_t)ops.size(); tmp_prog.n_layers = 2u; tmp_prog.regime = 2u;
    tmp_prog.require_0ulp = 1u; tmp_prog.scheme_owned = 1u; tmp_prog.unrolled_layers = 1u;
    tmp_prog.ops = ops.data();
    uint64_t dig = kont_plan_program_digest_fnv64(&tmp_prog);

    std::vector<uint32_t> words(ops.size() * 4u, 0u);
    for (size_t i = 0u; i < ops.size(); ++i) {
        words[i * 4u + 0u] = ci_pack_w0(ops[i].opcode, ops[i].src_slot_a, ops[i].src_slot_b);
        words[i * 4u + 1u] = ci_pack_w1(ops[i].dst_slot, ops[i].flags, ops[i].layer_idx);
        words[i * 4u + 2u] = ops[i].param0;
        words[i * 4u + 3u] = ops[i].param1;
    }

    /* Tampered digest MUST fail closed without disturbing active plan. */
    CHECK(kont_engine_install_plan_bytecode(eng, 2, 1, words.data(), (uint32_t)ops.size(), 2u, 1u, 2u, dig ^ 1ULL) == 0);
    CHECK(kont_engine_install_plan_bytecode(eng, 2, 1, words.data(), (uint32_t)ops.size(), 2u, 1u, 2u, dig) == 1);
    CHECK(kont_engine_active_plan_digest(eng) == dig);
    CHECK(kont_engine_active_plan_op_count(eng) == 16u);
    CHECK(kont_engine_active_plan_scheme_owned(eng) == 1u);
    CHECK(kont_engine_active_plan_unrolled_layers(eng) == 1u);
    CHECK(kont_engine_active_plan_fused_saved_ops(eng) == 2u);

    /* Execute via Scheme Plan Bytecode -> exact bit-for-bit memcmp == 0 parity! */
    kont_batch_reset(bc); kont_batch_push(bc, s_plan, 0u, 7, NULL);
    CHECK(kont_engine_batch_exec(eng, bc, 1, 1) == 1);
    CHECK(std::memcmp(ref_logits.data(), kont_engine_batch_logits_ptr(eng, 0u),
                      (size_t)m->vocab_size * sizeof(float)) == 0);

    /* 3. Register Layer-4 Bare-Pointer CUDA CUTLASS + FlashInfer providers (supports_audit_0ulp=0):
     *    - Under Audit0ULP (deterministic_gemm=1): BOTH MUST receive 0 dispatches!
     *    - Under FastCommodity (deterministic_gemm=0): BOTH MUST receive > 0 dispatches! */
    kont_linear_ops_t mock_cutlass = {
        KONT_LINEAR_PROV_CUDA_CUTLASS, "cuda-cutlass-ci-mock", KONT_BACKEND_CUDA,
        0, KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32) | KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16),
        ci_cuda_ext_avail, ci_cuda_cutlass_gemm
    };
    kont_attn_provider_ops_t mock_fi = {
        KONT_ATTN_PROV_FLASHINFER, "cuda-flashinfer-ci-mock", KONT_BACKEND_CUDA,
        0, KONT_ATTN_KIND_BIT_GQA,
        KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32) | KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16),
        ci_cuda_ext_avail, ci_cuda_flashinfer_attn
    };
    CHECK(kont_linear_register_external(&mock_cutlass) == 1);
    CHECK(kont_attn_register_external(&mock_fi) == 1);

    g_ci_cutlass_calls = 0ULL;
    g_ci_flashinfer_calls = 0ULL;
    kont_batch_reset(bc); kont_batch_push(bc, s_plan, 1u, 9, NULL);
    CHECK(kont_engine_batch_exec(eng, bc, 1, 1) == 1);
    CHECK(g_ci_cutlass_calls == 0ULL);
    CHECK(g_ci_flashinfer_calls == 0ULL);

    kont_batch_reset(bc); kont_batch_push(bc, s_plan, 2u, 11, NULL);
    CHECK(kont_engine_batch_exec(eng, bc, 0, 1) == 1);
    CHECK(g_ci_cutlass_calls > 0ULL);
    CHECK(g_ci_flashinfer_calls > 0ULL);

    kont_linear_register_external(NULL);
    kont_attn_register_external(NULL);

    /* 4. Real OS `dlopen()` Layer-4 shared-library plugin verification (Stage III):
     *    proves live dynamic symbol resolution, FastCommodity dispatch, Audit0ULP
     *    fail-closed isolation, and zero-leak unload with CUDA kernel count still 93u. */
    CHECK(kont_provider_plugin_self_test(std::getenv("KONTINUUM_REF_PROVIDER_PLUGIN_SO")) == 1);
    CHECK(kont_registry_kernel_count(KONT_BACKEND_CUDA) == 95u);

    (void)kont_seq_release_all(s_base);
    (void)kont_seq_release_all(s_plan);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    CHECK(kont_arena_live_blocks(a) == 0u);
    kont_arena_destroy(a);
    kont_model_destroy(m);
    return 0;
}

#endif /* KONT_VERIFY_CUDA_PLAN_PROVIDER_HPP */
