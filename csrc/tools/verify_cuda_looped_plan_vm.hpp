/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XVI CUDA CI Suite (`csrc/tools/verify_cuda_looped_plan_vm.hpp`):
 *   Verifies full NVIDIA CUDA Looped Recurrent Depth (`T=1..3`), `LoopCD-Hidden`,
 *   pass-gated core/coda LoRA, Signed FWHT + unrotated LoRA, unrolled Scheme Plan
 *   Bytecode, Semantic 3-Stage Slicing (`[0..cs)`, `[cs..ce)`, `[ce..L)` with both
 *   host `bc->X` and `KONT_SLICE_KEEP_GPU_X`), and `lstage = 3/2` Prelude+Core0 skip
 *   under strict `KONT_CUDA_CI_HOST_HARNESS` (zero new kernel registry entries: 93u).
 */

#ifndef KONT_VERIFY_CUDA_LOOPED_PLAN_VM_HPP
#define KONT_VERIFY_CUDA_LOOPED_PLAN_VM_HPP

#include <cmath>
#include <cstdio>
#include <cstring>
#include <unistd.h>
#include <vector>

static int ci_run_looped_seq(const char *bk, const kont_model_t *m,
                             const uint32_t *prompt, uint32_t len,
                             std::vector<float> &logits_out, int32_t *tok_out) {
    const uint32_t V = m->vocab_size;
    kont_arena_t *a = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng = a ? kont_engine_create(bk, m, a, 4u, 24u) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 4u, 24u);
    kont_seq_t *seq = a ? kont_seq_create(a, 8u) : NULL;
    if (!a || !eng || !bc || !seq) {
        if (seq) (void)kont_seq_release_all(seq);
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        if (a) kont_arena_destroy(a);
        return 0;
    }
    int ok = 1;
    for (uint32_t p = 0u; ok && p < len; ++p) {
        kont_batch_reset(bc);
        kont_batch_push(bc, seq, p, (int32_t)prompt[p], NULL);
        if (kont_engine_batch_exec(eng, bc, 1, (p + 1u == len) ? 1 : 0) != 1) ok = 0;
    }
    if (ok) {
        const float *lp = kont_engine_batch_logits_ptr(eng, 0u);
        if (!lp) ok = 0;
        else {
            logits_out.assign(lp, lp + V);
            if (tok_out) *tok_out = kont_batch_result_token(bc, 0u);
        }
    }
    (void)kont_seq_release_all(seq);
    if (ok && kont_arena_live_blocks(a) != 0u) ok = 0;
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(a);
    return ok;
}

static int verify_cuda_looped_plan_vm_and_3stage_slicing(void) {
    /* 1. Build 6-layer 3:1 Hybrid DeltaNet + GQA model (`SSASSS`, core=1..4, coda=4..6)
     *    round-tripped through real PTQ1_0 GGUF v3. */
    kont_model_t *m_f32 = kont_model_create_hybrid_ssm(
        6u, 128u, 4u, 2u, 1u, 4u, 32u, 32u, 4u, "SSASSS", 0u, 0u, 0u, 0u, 64u, 4u, 0x27b01dULL);
    CHECK(m_f32 != NULL);
    char gpath[256];
    std::snprintf(gpath, sizeof(gpath), "/tmp/kont_cu_looped_vm_%ld.gguf", (long)getpid());
    CHECK(kont_model_save_gguf(m_f32, gpath, (int32_t)KONT_DTYPE_PTQ1_0) == 1);
    kont_model_t *m_base = kont_model_load(gpath, "auto", "auto", 4u);
    kont_model_t *m_loop = kont_model_load(gpath, "auto", "auto", 4u);
    unlink(gpath);
    kont_model_destroy(m_f32);
    CHECK(m_base != NULL && m_loop != NULL);

    const uint32_t V = m_base->vocab_size;
    const uint32_t prompt[7] = { 3u, 17u, 42u, 7u, 19u, 55u, 11u };
    std::vector<float> l_base, l_t1, l_z2, l_z3, l_act3, l_cpu3, l_fw, l_fw_cpu;
    int32_t tok_base = -1, tok_t1 = -1, tok_z2 = -1, tok_z3 = -1, tok_a3 = -1, tok_cpu3 = -1, tok_fw = -1, tok_fw_cpu = -1;

    /* 2. Stock unlooped PTQ1_0 CUDA baseline */
    CHECK(ci_run_looped_seq("cuda", m_base, prompt, 7u, l_base, &tok_base) == 1);

    /* 3. Zero-init Looped Adapter: T=1, T=2, T=3 MUST be bit-exact (memcmp == 0) vs unlooped */
    CHECK(kont_model_attach_synthetic_looped_adapter(
        m_loop, 1u, 4u, 3u, 1u, 16u, 16u, 8u, 16.0f, 2u, 0.0f, 1, 0x1001ULL) == 1);
    CHECK(kont_model_logical_cache_slots(m_loop) == 6u);
    CHECK(ci_run_looped_seq("cuda", m_loop, prompt, 7u, l_t1, &tok_t1) == 1);
    CHECK(tok_t1 == tok_base && std::memcmp(l_t1.data(), l_base.data(), (size_t)V * sizeof(float)) == 0);

    CHECK(kont_model_set_loop_passes(m_loop, 2u) == 1);
    CHECK(kont_model_logical_cache_slots(m_loop) == 9u);
    CHECK(ci_run_looped_seq("cuda", m_loop, prompt, 7u, l_z2, &tok_z2) == 1);
    CHECK(tok_z2 == tok_base && std::memcmp(l_z2.data(), l_base.data(), (size_t)V * sizeof(float)) == 0);

    CHECK(kont_model_set_loop_passes(m_loop, 3u) == 1);
    CHECK(kont_model_logical_cache_slots(m_loop) == 12u);
    CHECK(ci_run_looped_seq("cuda", m_loop, prompt, 7u, l_z3, &tok_z3) == 1);
    CHECK(tok_z3 == tok_base && std::memcmp(l_z3.data(), l_base.data(), (size_t)V * sizeof(float)) == 0);

    /* 4. Active perturbed Looped Adapter + LoopCD-Hidden (omega=0.15) at T=3: CUDA == CPU parity */
    CHECK(kont_model_attach_synthetic_looped_adapter(
        m_loop, 1u, 4u, 3u, 3u, 16u, 16u, 8u, 16.0f, 2u, 0.15f, 0, 0x2026ULL) == 1);
    CHECK(ci_run_looped_seq("cuda", m_loop, prompt, 7u, l_act3, &tok_a3) == 1);
    CHECK(ci_run_looped_seq("cpu",  m_loop, prompt, 7u, l_cpu3, &tok_cpu3) == 1);
    {
        float max_diff_base = 0.0f, max_err_cpu = 0.0f;
        for (uint32_t v = 0u; v < V; ++v) {
            float db = std::fabs(l_act3[v] - l_base[v]);
            float ec = std::fabs(l_act3[v] - l_cpu3[v]);
            if (db > max_diff_base) max_diff_base = db;
            if (ec > max_err_cpu)   max_err_cpu   = ec;
        }
        CHECK(max_diff_base > 1e-3f);
        CHECK(tok_a3 == tok_cpu3 && max_err_cpu < 5e-4f);
    }

    /* 5. Active Signed FWHT (block=32) + Unrotated LoRA at T=3: CUDA == CPU parity */
    {
        float signs[128];
        for (uint32_t i = 0u; i < 128u; ++i) signs[i] = ((i * 7u + 3u) & 1u) ? 1.0f : -1.0f;
        CHECK(kont_model_set_hadamard(m_loop, 32u, signs) == 1);
        CHECK(ci_run_looped_seq("cuda", m_loop, prompt, 7u, l_fw, &tok_fw) == 1);
        CHECK(ci_run_looped_seq("cpu",  m_loop, prompt, 7u, l_fw_cpu, &tok_fw_cpu) == 1);
        float max_err = 0.0f;
        for (uint32_t v = 0u; v < V; ++v) {
            float e = std::fabs(l_fw[v] - l_fw_cpu[v]);
            if (e > max_err) max_err = e;
        }
        CHECK(tok_fw == tok_fw_cpu && max_err < 5e-4f);
        CHECK(kont_model_set_hadamard(m_loop, 0u, NULL) == 1);
    }

    /* 6. Live engine: Dynamic T=1 -> T=3 escalation, Unrolled Scheme Plan Bytecode,
     *    Semantic 3-Stage Slicing (`[0..1)`, `[1..4)`, `[4..6)` with host X & KEEP_GPU_X),
     *    B=1 == B=4 batch invariance, and `lstage = 3/2` Prelude+Core0 skip! */
    {
        kont_arena_t *ar = kont_arena_create(128u, kont_model_kv_block_bytes(m_loop));
        kont_engine_t *en = ar ? kont_engine_create("cuda", m_loop, ar, 4u, 24u) : NULL;
        kont_batch_ctx_t *bc = kont_batch_ctx_create(m_loop, 4u, 24u);
        CHECK(ar && en && bc);

        /* 6a. Dynamic T=1 -> T=3 escalation on the SAME live engine + arena */
        kont_seq_t *s_t1 = kont_seq_create(ar, 8u);
        kont_seq_t *s_t3 = kont_seq_create(ar, 8u);
        CHECK(s_t1 && s_t3);
        CHECK(kont_model_set_loop_passes(m_loop, 1u) == 1);
        for (uint32_t p = 0u; p < 7u; ++p) {
            kont_batch_reset(bc); kont_batch_push(bc, s_t1, p, (int32_t)prompt[p], NULL);
            CHECK(kont_engine_batch_exec(en, bc, 1, (p == 6u) ? 1 : 0) == 1);
        }
        CHECK(std::memcmp(kont_engine_batch_logits_ptr(en, 0u), l_base.data(), (size_t)V * sizeof(float)) == 0);

        CHECK(kont_model_set_loop_passes(m_loop, 3u) == 1);
        for (uint32_t p = 0u; p < 7u; ++p) {
            kont_batch_reset(bc); kont_batch_push(bc, s_t3, p, (int32_t)prompt[p], NULL);
            CHECK(kont_engine_batch_exec(en, bc, 1, (p == 6u) ? 1 : 0) == 1);
        }
        CHECK(std::memcmp(kont_engine_batch_logits_ptr(en, 0u), l_act3.data(), (size_t)V * sizeof(float)) == 0);

        /* 6b. Install unrolled 6-layer Hybrid Scheme Plan Bytecode */
        std::vector<kont_plan_op_t> ops;
        const uint8_t f0 = (uint8_t)KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;
        const uint8_t fi = (uint8_t)(KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK | KONT_PLAN_OP_FLAG_ALLOW_INPLACE);
        for (uint16_t l = 0u; l < 6u; ++l) {
            ops.push_back({ KONT_PLAN_OP_RMSNORM_ATT, KONT_SCRATCH_X, KONT_SCRATCH_NONE, KONT_SCRATCH_XB, f0, l, 0u, 0u });
            if (m_loop->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
                ops.push_back({ KONT_PLAN_OP_SSM_DELTANET, KONT_SCRATCH_XB, KONT_SCRATCH_NONE, KONT_SCRATCH_XB, fi, l, 0u, 0u });
            } else {
                ops.push_back({ KONT_PLAN_OP_QKV_PROJ,     KONT_SCRATCH_XB, KONT_SCRATCH_NONE, KONT_SCRATCH_Q, f0, l, 0u, 0u });
                ops.push_back({ KONT_PLAN_OP_ROPE_SCATTER, KONT_SCRATCH_Q,  KONT_SCRATCH_K,    KONT_SCRATCH_KV_CACHE, f0, l, 0u, 0u });
                ops.push_back({ KONT_PLAN_OP_GQA_ATTN,     KONT_SCRATCH_Q,  KONT_SCRATCH_KV_CACHE, KONT_SCRATCH_XB, f0, l, 0u, 0u });
            }
            ops.push_back({ KONT_PLAN_OP_O_PROJ,           KONT_SCRATCH_XB, KONT_SCRATCH_NONE, KONT_SCRATCH_XB2, f0, l, 0u, 0u });
            ops.push_back({ KONT_PLAN_OP_RESIDUAL_RMS_FFN, KONT_SCRATCH_X,  KONT_SCRATCH_XB2,  KONT_SCRATCH_XB,  f0, l, 0u, 0u });
            ops.push_back({ KONT_PLAN_OP_DENSE_SWIGLU_FFN, KONT_SCRATCH_XB, KONT_SCRATCH_NONE, KONT_SCRATCH_XB2, f0, l, 0u, 0u });
            ops.push_back({ KONT_PLAN_OP_RESIDUAL_ADD,     KONT_SCRATCH_X,  KONT_SCRATCH_XB2,  KONT_SCRATCH_X,   fi, l, 0u, 0u });
        }
        kont_plan_program_t tmp_prog;
        std::memset(&tmp_prog, 0, sizeof(tmp_prog));
        tmp_prog.magic = KONT_PLAN_MAGIC; tmp_prog.version = KONT_PLAN_VERSION;
        tmp_prog.op_count = (uint32_t)ops.size(); tmp_prog.n_layers = 6u; tmp_prog.regime = 2u;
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
        CHECK(kont_engine_install_plan_bytecode(en, 2, 1, words.data(), (uint32_t)ops.size(), 6u, 1u, 0u, dig) == 1);

        /* 6c. Semantic 3-Stage Slicing `[0..1)`, `[1..4)`, `[4..6)` (both host-X and KEEP_GPU_X)
         *     and B=1 == B=4 batch invariance on top of forked `s_t3`! */
        kont_seq_t *s_ref  = kont_seq_fork(s_t3);
        kont_seq_t *s_sl_h = kont_seq_fork(s_t3);
        kont_seq_t *s_sl_g = kont_seq_fork(s_t3);
        kont_seq_t *s_st2  = kont_seq_fork(s_t3);
        kont_seq_t *s_b4[4];
        for (uint32_t b = 0u; b < 4u; ++b) { s_b4[b] = kont_seq_fork(s_t3); CHECK(s_b4[b] != NULL); }
        CHECK(s_ref && s_sl_h && s_sl_g && s_st2);

        const int32_t next_tok = (tok_a3 >= 0 && (uint32_t)tok_a3 < V) ? tok_a3 : 5;
        kont_batch_reset(bc); kont_batch_push(bc, s_ref, 7u, next_tok, NULL);
        CHECK(kont_engine_batch_exec(en, bc, 1, 1) == 1);
        std::vector<float> ref_next(kont_engine_batch_logits_ptr(en, 0u),
                                    kont_engine_batch_logits_ptr(en, 0u) + V);

        /* B=1 == B=4 memcmp==0 under Plan-VM Looped T=3 */
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < 4u; ++b) {
            kont_batch_push(bc, s_b4[b], 7u, (b == 0u) ? next_tok : (int32_t)((next_tok + b * 7u) % V), NULL);
        }
        CHECK(kont_engine_batch_exec(en, bc, 1, 1) == 4);
        CHECK(std::memcmp(ref_next.data(), kont_engine_batch_logits_ptr(en, 0u), (size_t)V * sizeof(float)) == 0);

        /* Semantic 3-Stage Slicing: host bc->X transfer (mode=0) AND KONT_SLICE_KEEP_GPU_X (mode=1) */
        const uint32_t cuts[3][2] = { { 0u, 1u }, { 1u, 4u }, { 4u, 6u } };
        for (int keep_gpu = 0; keep_gpu <= 1; ++keep_gpu) {
            kont_seq_t *s_sl = keep_gpu ? s_sl_g : s_sl_h;
            for (int c = 0; c < 3; ++c) {
                uint32_t fl = (c == 0 ? KONT_SLICE_ENTRY_EMBED : KONT_SLICE_ENTRY_LOAD_X) |
                              (c == 2 ? KONT_SLICE_EXIT_LOGITS : KONT_SLICE_EXIT_SAVE_X) |
                              (keep_gpu ? KONT_SLICE_KEEP_GPU_X : 0u);
                kont_batch_reset(bc);
                kont_batch_push(bc, s_sl, 7u, next_tok, NULL);
                kont_batch_set_layer_slice_plan(bc, cuts[c][0], cuts[c][1], fl);
                CHECK(kont_engine_batch_exec(en, bc, 1, (c == 2) ? 1 : 0) == 1);
            }
            kont_batch_set_layer_slice_plan(bc, 0u, 0u, 0u);
            CHECK(std::memcmp(ref_next.data(), kont_engine_batch_logits_ptr(en, 0u), (size_t)V * sizeof(float)) == 0);
        }

        /* 6d. Self-Spec Stage 3 (`lstage=3` Prelude+Core0 capture) + Stage 2 (`lstage=2` skip):
         *     MUST match single-shot `lstage=0` bit-for-bit (`memcmp == 0`) & bump `looped_prelude_skips`! */
        std::vector<float> anc_buf(128u, 0.0f), c0_buf(128u, 0.0f);
        bc->looped_anchor_buf   = anc_buf.data();
        bc->looped_core0_buf    = c0_buf.data();
        bc->looped_buf_cap_rows = 1u;
        bc->looped_prelude_skips = 0ULL;

        kont_batch_reset(bc); kont_batch_push(bc, s_st2, 7u, next_tok, NULL);
        bc->looped_stage_mode = 3u;
        CHECK(kont_engine_batch_exec(en, bc, 1, 0) == 1);
        CHECK(bc->looped_prelude_skips == 0ULL);

        kont_batch_reset(bc); kont_batch_push(bc, s_st2, 7u, next_tok, NULL);
        bc->looped_stage_mode = 2u;
        CHECK(kont_engine_batch_exec(en, bc, 1, 1) == 1);
        CHECK(bc->looped_prelude_skips == 1ULL);
        CHECK(std::memcmp(ref_next.data(), kont_engine_batch_logits_ptr(en, 0u), (size_t)V * sizeof(float)) == 0);
        bc->looped_stage_mode = 0u;
        bc->looped_anchor_buf = NULL; bc->looped_core0_buf = NULL; bc->looped_buf_cap_rows = 0u;

        /* 6e. Stop-Loss #2: CUDA kernel registry count strictly pinned (95u incl. Stage XIX-2 PTQ1 TC 16x32/32x32)! */
        CHECK(kont_registry_kernel_count(KONT_BACKEND_CUDA) == 95u);

        for (uint32_t b = 0u; b < 4u; ++b) (void)kont_seq_release_all(s_b4[b]);
        (void)kont_seq_release_all(s_st2);
        (void)kont_seq_release_all(s_sl_g);
        (void)kont_seq_release_all(s_sl_h);
        (void)kont_seq_release_all(s_ref);
        (void)kont_seq_release_all(s_t3);
        (void)kont_seq_release_all(s_t1);
        CHECK(kont_arena_live_blocks(ar) == 0u);
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(en);
        kont_arena_destroy(ar);
    }

    kont_model_destroy(m_loop);
    kont_model_destroy(m_base);
    return 0;
}

#endif /* KONT_VERIFY_CUDA_LOOPED_PLAN_VM_HPP */
