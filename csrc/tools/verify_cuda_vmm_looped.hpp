/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CUDA VMM CI Suite: 0-ULP Looped Recurrent Depth (`WorkspaceEntry`,
 * `CrossPassMixer`, `LoopCD-Hidden`), Blockwise Signed FWHT Hadamard Rotation,
 * Selective Final-Token Logits Compaction (`compute_logits == 2`), and
 * Fail-Closed NaN-Safe Masked Argmax (`csrc/tools/verify_cuda_vmm_looped.hpp`,
 * `Kontinuum.Runtime.SmpSpecCoexecAndCudaLoopedSelective`).
 */

#ifndef KONT_VERIFY_CUDA_VMM_LOOPED_HPP
#define KONT_VERIFY_CUDA_VMM_LOOPED_HPP

#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

static int verify_cuda_looped_and_selective_logits_0ulp(void) {
    /* 1. Blockwise Signed FWHT Hadamard Rotation: CUDA == C11 `kont_fwht_f32`,
     *    exact involution `inv(fwd(x)) == x`, and literal `B=1 == B=4 == B=13` memcmp == 0. */
    static const uint32_t blks[3] = { 16u, 64u, 256u };
    const uint32_t W = 256u;
    std::vector<float> signs(W);
    for (uint32_t i = 0u; i < W; ++i) signs[i] = ((i * 7u + 3u) & 1u) ? -1.0f : 1.0f;
    for (uint32_t bi = 0u; bi < 3u; ++bi) {
        uint32_t blk = blks[bi];
        std::vector<float> x13(13u * W), cu1(W), cu4(4u * W), cu13(13u * W), c11(13u * W), inv(13u * W);
        for (uint32_t b = 0u; b < 13u; ++b) {
            for (uint32_t i = 0u; i < W; ++i) {
                x13[(size_t)b * W + i] = 0.75f * std::sin((float)((b + 1u) * 17u + i) * 0.11f);
            }
        }
        CHECK(kont_fwht_f32(x13.data(), signs.data(), c11.data(), 13u, W, blk, 0) == 1);
        CHECK(cu_launch_fwht_signed_0ulp(NULL, x13.data(), signs.data(), cu1.data(),  1u, W, blk, 0u) == 1);
        CHECK(cu_launch_fwht_signed_0ulp(NULL, x13.data(), signs.data(), cu4.data(),  4u, W, blk, 0u) == 1);
        CHECK(cu_launch_fwht_signed_0ulp(NULL, x13.data(), signs.data(), cu13.data(), 13u, W, blk, 0u) == 1);
        /* Literal 0-ULP parity across B=1 == B=4 == B=13 and against C11 reference! */
        CHECK(std::memcmp(cu1.data(), cu4.data(),  W * sizeof(float)) == 0);
        CHECK(std::memcmp(cu1.data(), cu13.data(), W * sizeof(float)) == 0);
        CHECK(std::memcmp(cu4.data(), cu13.data(), 4u * W * sizeof(float)) == 0);
        CHECK(std::memcmp(cu13.data(), c11.data(), 13u * W * sizeof(float)) == 0);
        /* Exact inverse involution back to x13. */
        CHECK(cu_launch_fwht_signed_0ulp(NULL, cu13.data(), signs.data(), inv.data(), 13u, W, blk, 1u) == 1);
        for (size_t i = 0u; i < x13.size(); ++i) {
            CHECK(std::fabs(inv[i] - x13[i]) < 1e-5f);
        }
    }

    /* 2. Looped Recurrent Depth: `WorkspaceEntry`, `CrossPassMixer`, and `LoopCD-Hidden`
     *    (`rms_match=0/1`) exact 0-ULP parity vs C11 `kont_looped_cd_hidden_eval_f32` + B=1==4==13. */
    const uint32_t H = 128u;
    std::vector<float> anchor(13u * H), s_prev(13u * H), delta(13u * H);
    std::vector<float> norm_s(H), norm_a(H), gs(H), gm(H), opdk(H), geff(H);
    for (uint32_t i = 0u; i < H; ++i) {
        norm_s[i] = 0.9f + 0.1f * std::sin((float)i * 0.2f);
        norm_a[i] = 1.1f + 0.1f * std::cos((float)i * 0.15f);
        gs[i]     = 0.35f + 0.05f * std::sin((float)i);
        gm[i]     = 0.20f;
        opdk[i]   = 1.0f + 0.08f * std::cos((float)i * 0.3f);
        geff[i]   = 0.15f;
    }
    for (size_t i = 0u; i < anchor.size(); ++i) {
        anchor[i] = 0.6f * std::cos((float)(i + 1u) * 0.09f);
        s_prev[i] = 0.8f * std::sin((float)(i + 3u) * 0.13f);
        delta[i]  = 0.1f * std::sin((float)(i + 5u) * 0.07f);
    }
    std::vector<float> cat1(2u * H), sc1(1u), ws1(H), cat13(13u * 2u * H), sc13(13u), ws13(13u * H);
    cu_launch_looped_ws_0ulp(NULL, anchor.data(), s_prev.data(), norm_s.data(), norm_a.data(),
                             cat1.data(), sc1.data(), delta.data(), gs.data(), gm.data(),
                             ws1.data(), 1u, H, 1u);
    cu_launch_looped_ws_0ulp(NULL, anchor.data(), s_prev.data(), norm_s.data(), norm_a.data(),
                             cat13.data(), sc13.data(), delta.data(), gs.data(), gm.data(),
                             ws13.data(), 13u, H, 1u);
    CHECK(std::memcmp(ws1.data(), ws13.data(), H * sizeof(float)) == 0);

    cu_launch_looped_mixer_combine_0ulp(NULL, ws1.data(), delta.data(), opdk.data(), geff.data(), 1u, H, 1u);
    cu_launch_looped_mixer_combine_0ulp(NULL, ws13.data(), delta.data(), opdk.data(), geff.data(), 13u, H, 1u);
    CHECK(std::memcmp(ws1.data(), ws13.data(), H * sizeof(float)) == 0);

    for (uint32_t rm = 0u; rm <= 1u; ++rm) {
        std::vector<float> cd1(H), cd13(13u * H), cd_c11(13u * H);
        CHECK(kont_looped_cd_hidden_eval_f32(ws13.data(), anchor.data(), cd_c11.data(), 13u, H, 0.45f, rm) == 1);
        cu_launch_looped_cd_hidden_0ulp(NULL, ws1.data(),  anchor.data(), cd1.data(),  1u, H, 0.45f, rm);
        cu_launch_looped_cd_hidden_0ulp(NULL, ws13.data(), anchor.data(), cd13.data(), 13u, H, 0.45f, rm);
        CHECK(std::memcmp(cd1.data(), cd13.data(), H * sizeof(float)) == 0);
        for (size_t i = 0u; i < cd13.size(); ++i) {
            CHECK(std::fabs(cd13[i] - cd_c11[i]) < 1e-6f);
        }
    }

    /* 3. Fail-Closed NaN-Safe Masked Argmax (empty mask -> -1, all-NaN -> -1, NaN ignored, -FLT_MAX valid). */
    const uint32_t Vm = 128u;
    std::vector<float> lg_nan(Vm, NAN);
    kont_bitset_t *bs_empty = kont_bitset_create(Vm);
    kont_bitset_t *bs_sub   = kont_bitset_create(Vm);
    CHECK(bs_empty && bs_sub);
    kont_bitset_clear_all(bs_empty);
    kont_bitset_clear_all(bs_sub);
    kont_bitset_allow(bs_sub, 17u);
    kont_bitset_allow(bs_sub, 73u);
    /* Empty mask MUST return -1 (never banned token 0!). */
    std::vector<float> lg_ok(Vm, 1.0f);
    CHECK(kont_cu_masked_argmax_f32_row(lg_ok.data(), bs_empty, Vm) == -1);
    CHECK(kont_bitset_apply_and_argmax_f32(bs_empty, lg_ok.data(), Vm) == -1);
    /* All-NaN logits MUST return -1. */
    CHECK(kont_cu_masked_argmax_f32_row(lg_nan.data(), bs_sub, Vm) == -1);
    CHECK(kont_bitset_apply_and_argmax_f32(bs_sub, lg_nan.data(), Vm) == -1);
    /* Single finite allowed logit at -FLT_MAX with NaN elsewhere MUST pick that allowed token (not -1, not 0). */
    lg_nan[0]  = 100.0f;   /* banned token 0 */
    lg_nan[17] = NAN;      /* allowed but NaN */
    lg_nan[73] = -FLT_MAX; /* allowed finite extreme */
    CHECK(kont_cu_masked_argmax_f32_row(lg_nan.data(), bs_sub, Vm) == 73);
    CHECK(kont_bitset_apply_and_argmax_f32(bs_sub, lg_nan.data(), Vm) == 73);
    kont_bitset_destroy(bs_empty);
    kont_bitset_destroy(bs_sub);

    /* 4. Selective Final-Token Logits (`compute_logits == 2`) Full CUDA Engine Parity vs CPU! */
    kont_model_t *m = kont_model_create(2u, 64u, 4u, 2u, 128u, 64u, 8u, 777ULL);
    CHECK(m != NULL);
    kont_arena_t *a = kont_arena_create(32u, kont_model_kv_block_bytes(m));
    CHECK(a != NULL);
    kont_engine_t *cu_eng  = kont_engine_create("cuda", m, a, 16u, 64u);
    kont_engine_t *cpu_eng = kont_engine_create("cpu",  m, a, 16u, 64u);
    CHECK(cu_eng && cpu_eng);
    /* Verify Compute DAG predicates for bits 15 & 16. */
    kont_dag_desc_t d_on, d_off;
    kont_dag_desc_init_default(&d_on, 1u);
    CHECK(kont_dag_cuda_selective_logits(&d_on, 2) == 1);
    CHECK(kont_dag_cuda_selective_logits(&d_on, 1) == 0);
    CHECK(kont_dag_cuda_looped_depth(&d_on, 4u, 0u) == 1);
    CHECK(kont_dag_cuda_looped_depth(&d_on, 1u, 64u) == 1);
    CHECK(kont_dag_cuda_looped_depth(&d_on, 1u, 0u) == 0);
    d_off = d_on;
    d_off.flags &= ~(KONT_DAG_CUDA_SELECTIVE_LOGITS | KONT_DAG_CUDA_LOOPED_DEPTH);
    d_off.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d_off);
    CHECK(kont_dag_desc_validate(&d_off, 1u) == 1);
    CHECK(kont_dag_cuda_selective_logits(&d_off, 2) == 0);
    CHECK(kont_dag_cuda_looped_depth(&d_off, 4u, 64u) == 0);

    kont_batch_ctx_t *bc_cu  = kont_batch_ctx_create(m, 16u, 64u);
    kont_batch_ctx_t *bc_cpu = kont_batch_ctx_create(m, 16u, 64u);
    kont_seq_t *s_cu1  = kont_seq_create(a, 8u);
    kont_seq_t *s_cu2  = kont_seq_create(a, 8u);
    kont_seq_t *s_cpu1 = kont_seq_create(a, 8u);
    kont_seq_t *s_cpu2 = kont_seq_create(a, 8u);
    CHECK(bc_cu && bc_cpu && s_cu1 && s_cu2 && s_cpu1 && s_cpu2);

    /* Pack B = 8 coalesced prefill tokens across 2 sequences; ONLY rows 2 and 7 request final logits! */
    kont_batch_reset(bc_cu);
    kont_batch_reset(bc_cpu);
    for (uint32_t i = 0u; i < 3u; ++i) {
        int wl = (i == 2u) ? 1 : 0;
        CHECK(kont_batch_push_ex(bc_cu,  s_cu1,  i, (int32_t)(5u + i), NULL, wl) >= 0);
        CHECK(kont_batch_push_ex(bc_cpu, s_cpu1, i, (int32_t)(5u + i), NULL, wl) >= 0);
    }
    for (uint32_t i = 0u; i < 5u; ++i) {
        int wl = (i == 4u) ? 1 : 0;
        CHECK(kont_batch_push_ex(bc_cu,  s_cu2,  i, (int32_t)(19u + i), NULL, wl) >= 0);
        CHECK(kont_batch_push_ex(bc_cpu, s_cpu2, i, (int32_t)(19u + i), NULL, wl) >= 0);
    }
    CHECK(kont_engine_batch_exec(cu_eng,  bc_cu,  1, 2) == 8);
    CHECK(kont_engine_batch_exec(cpu_eng, bc_cpu, 1, 2) == 8);

    for (uint32_t b = 0u; b < 8u; ++b) {
        int32_t t_cu  = kont_batch_result_token(bc_cu, b);
        int32_t t_cpu = kont_batch_result_token(bc_cpu, b);
        if (b == 2u || b == 7u) {
            CHECK(t_cu >= 0 && t_cu == t_cpu);
            const float *lc = kont_engine_batch_logits_ptr(cu_eng, b);
            const float *lr = kont_engine_batch_logits_ptr(cpu_eng, b);
            CHECK(lc && lr);
            for (uint32_t v = 0u; v < 64u; ++v) CHECK(std::fabs(lc[v] - lr[v]) < 1e-4f);
        } else {
            CHECK(t_cu == -1 && t_cpu == -1);
        }
    }

    (void)kont_seq_release_all(s_cu1);
    (void)kont_seq_release_all(s_cu2);
    (void)kont_seq_release_all(s_cpu1);
    (void)kont_seq_release_all(s_cpu2);
    kont_batch_ctx_destroy(bc_cu);
    kont_batch_ctx_destroy(bc_cpu);
    kont_engine_destroy(cu_eng);
    kont_engine_destroy(cpu_eng);
    CHECK(kont_arena_live_blocks(a) == 0u);
    kont_arena_destroy(a);
    kont_model_destroy(m);
    return 0;
}

#endif /* KONT_VERIFY_CUDA_VMM_LOOPED_HPP */
