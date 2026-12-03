;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Conformance Verifiers, Microbenchmarks, and E2E Fixture Emitters FFI.
;;; Re-exported transparently by `:tao3k/kontinuum/csrc/ffi`.

(export
  ;; Backend & Format Conformance Verifiers
  c-kont-backend-verify-0ulp
  c-kont-backend-bench-bitset-152k
  c-kont-verify-safetensors-roundtrip
  c-kont-verify-gguf-roundtrip
  c-kont-verify-qwen3-qk-norm-parity
  c-kont-verify-multiarch-qwen3-llama3-0ulp
  c-kont-verify-kv-quant-0ulp
  c-kont-verify-mla-moe-0ulp
  c-kont-verify-mla-moe-gguf-0ulp
  c-kont-verify-mla-moe-safetensors-0ulp
  c-kont-verify-fp8-block-scale-0ulp
  c-kont-bench-mla-moe-ms
  c-kont-emit-mla-moe-e2e-fixture
  c-kont-emit-multiarch-e2e-fixture
  ;; Hybrid SSM & Lineage-GQA Verifiers, Benchmarks & Fixture Emitters
  c-kont-verify-hybrid-ssm-0ulp
  c-kont-verify-hybrid-ssm-gguf-0ulp
  c-kont-verify-hybrid-ssm-spec-0ulp
  c-kont-verify-hybrid-ssm-safetensors-0ulp
  c-kont-verify-hybrid-ssm-fp8-block-0ulp
  c-kont-verify-hybrid-ssm-simd-lineage-0ulp
  c-kont-bench-hybrid-ssm-spec-ms
  c-kont-bench-hybrid-ssm-simd-lineage-ms
  c-kont-emit-hybrid-ssm-e2e-fixture
  c-kont-emit-hybrid-ssm-fp8-block-e2e-fixture
  c-kont-verify-mxfp4-e2e-0ulp
  c-kont-emit-mxfp4-e2e-fixture
  c-kont-verify-looped-ptq1-0ulp
  c-kont-verify-looped-self-spec-0ulp
  c-kont-bench-ptq1-gemm-gbs
  c-kont-ptq1-quantize-dequant-f32
  c-kont-mxfp4-quantize-dequant-f32
  c-kont-q8-0-kv-quantize-dequant-f32
  c-kont-fp8-e4m3-pack-dequant-f32
  c-kont-fp8-e4m3-dequant-u8-f32
  c-kont-fp8-2d-block-matvec-f32
  c-kont-prefix-block-hashes-s32
  c-kont-core-ops-eval-f32
  c-kont-fwht-f32
  c-kont-looped-cd-hidden-eval-f32
  c-kont-sample-logits-ex-f32
  c-kont-tok-create-synthetic-bpe
  c-kont-tok-encode-into-s32-off
  c-kont-tok-encode-u8-into-s32-off
  c-kont-bpe-decode-utf8-cp
  c-kont-st-hdr-bounds-valid
  c-kont-st-shard-filename-safe
  c-kont-gguf-align-up-checked
  c-kont-format-fnv64-span-u8
  c-kont-container-check-st-header
  c-kont-container-check-st-shard-name
  c-kont-container-check-gguf-align
  c-kont-container-check-fp8-block-size
  c-kont-container-check-mxfp4-pair
  c-kont-lineage-build-plan-flat
  c-kont-plas-step-arrays
  c-kont-dtype-matrix-bytes
  c-kont-dtype-supports-0ulp
  c-kont-dtype-quant-mxfp4-rows-f32
  c-kont-dtype-dequant-rows-f32
  ;; Engine Pipeline, COW, Linear Provider & Speculative Conformance Oracles
  c-kont-verify-selective-logits-0ulp
  c-kont-verify-dual-slot-logits-overlap-0ulp
  c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch
  c-kont-verify-two-tier-offload-0ulp
  c-kont-verify-async-prefetch-0ulp
  c-kont-verify-cow-tree-decode
  c-kont-verify-partial-block-cow-isolation
  c-kont-linear-backend-self-test
  c-kont-linear-mps-verify-and-bench-f64
  c-kont-linear-mps-bench-real-model-f64
  c-kont-model-spec-self-test
  c-kont-verify-lineage-gqa-0ulp
  c-kont-verify-coalesced-spec-batch-parity
  c-kont-verify-spec-coexec-dfa-sampling-0ulp
  c-kont-verify-speculative-cow-parity
  c-kont-verify-speculative-tree-cow-parity
  c-kont-verify-fused-swiglu-0ulp
  c-kont-verify-fused-qkv-0ulp
  c-kont-verify-q4-lm-head-vec4-0ulp
  c-kont-verify-ext-quant-tiled-0ulp
  c-kont-verify-lineage-pool-isolation-and-0ulp)

(extern
  c-kont-backend-verify-0ulp
  c-kont-backend-bench-bitset-152k
  c-kont-verify-safetensors-roundtrip
  c-kont-verify-gguf-roundtrip
  c-kont-verify-qwen3-qk-norm-parity
  c-kont-verify-multiarch-qwen3-llama3-0ulp
  c-kont-verify-kv-quant-0ulp
  c-kont-verify-mla-moe-0ulp
  c-kont-verify-mla-moe-gguf-0ulp
  c-kont-verify-mla-moe-safetensors-0ulp
  c-kont-verify-fp8-block-scale-0ulp
  c-kont-bench-mla-moe-ms
  c-kont-emit-mla-moe-e2e-fixture
  c-kont-emit-multiarch-e2e-fixture
  c-kont-verify-hybrid-ssm-0ulp
  c-kont-verify-hybrid-ssm-gguf-0ulp
  c-kont-verify-hybrid-ssm-spec-0ulp
  c-kont-verify-hybrid-ssm-safetensors-0ulp
  c-kont-verify-hybrid-ssm-fp8-block-0ulp
  c-kont-verify-hybrid-ssm-simd-lineage-0ulp
  c-kont-bench-hybrid-ssm-spec-ms
  c-kont-bench-hybrid-ssm-simd-lineage-ms
  c-kont-emit-hybrid-ssm-e2e-fixture
  c-kont-emit-hybrid-ssm-fp8-block-e2e-fixture
  c-kont-verify-mxfp4-e2e-0ulp
  c-kont-emit-mxfp4-e2e-fixture
  c-kont-verify-looped-ptq1-0ulp
  c-kont-verify-looped-self-spec-0ulp
  c-kont-bench-ptq1-gemm-gbs
  c-kont-ptq1-quantize-dequant-f32
  c-kont-mxfp4-quantize-dequant-f32
  c-kont-q8-0-kv-quantize-dequant-f32
  c-kont-fp8-e4m3-pack-dequant-f32
  c-kont-fp8-e4m3-dequant-u8-f32
  c-kont-fp8-2d-block-matvec-f32
  c-kont-prefix-block-hashes-s32
  c-kont-core-ops-eval-f32
  c-kont-fwht-f32
  c-kont-looped-cd-hidden-eval-f32
  c-kont-sample-logits-ex-f32
  c-kont-tok-create-synthetic-bpe
  c-kont-tok-encode-into-s32-off
  c-kont-tok-encode-u8-into-s32-off
  c-kont-bpe-decode-utf8-cp
  c-kont-st-hdr-bounds-valid
  c-kont-st-shard-filename-safe
  c-kont-gguf-align-up-checked
  c-kont-format-fnv64-span-u8
  c-kont-container-check-st-header
  c-kont-container-check-st-shard-name
  c-kont-container-check-gguf-align
  c-kont-container-check-fp8-block-size
  c-kont-container-check-mxfp4-pair
  c-kont-lineage-build-plan-flat
  c-kont-plas-step-arrays
  c-kont-dtype-matrix-bytes
  c-kont-dtype-supports-0ulp
  c-kont-dtype-quant-mxfp4-rows-f32
  c-kont-dtype-dequant-rows-f32
  c-kont-verify-selective-logits-0ulp
  c-kont-verify-dual-slot-logits-overlap-0ulp
  c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch
  c-kont-verify-two-tier-offload-0ulp
  c-kont-verify-async-prefetch-0ulp
  c-kont-verify-cow-tree-decode
  c-kont-verify-partial-block-cow-isolation
  c-kont-linear-backend-self-test
  c-kont-linear-mps-verify-and-bench-f64
  c-kont-linear-mps-bench-real-model-f64
  c-kont-model-spec-self-test
  c-kont-verify-lineage-gqa-0ulp
  c-kont-verify-coalesced-spec-batch-parity
  c-kont-verify-spec-coexec-dfa-sampling-0ulp
  c-kont-verify-speculative-cow-parity
  c-kont-verify-speculative-tree-cow-parity
  c-kont-verify-fused-swiglu-0ulp
  c-kont-verify-fused-qkv-0ulp
  c-kont-verify-q4-lm-head-vec4-0ulp
  c-kont-verify-ext-quant-tiled-0ulp
  c-kont-verify-lineage-pool-isolation-and-0ulp)

(begin-foreign
  (c-declare "#include <string.h>")
  (c-declare "#include \"kont_abi.h\"")
  (c-declare "#include \"kont_sampler.h\"")
  (c-declare "#include \"kont_linear_backend.h\"")
  (c-declare "#include \"kont_model_spec.h\"")
  (c-declare "static int32_t kont_linear_mps_verify_and_bench_f64_shim(uint32_t B, uint32_t H, uint32_t F, uint32_t iters, ___SCMOBJ out_f64) { double mps_ms = 0.0, audit_ms = 0.0; float max_d = 0.0f; int32_t ok = kont_linear_mps_verify_and_bench(B, H, F, iters, &mps_ms, &audit_ms, &max_d); double *o = ___CAST(double *, ___BODY_AS(out_f64, ___tF64VECTOR)); o[0] = mps_ms; o[1] = audit_ms; o[2] = (double)max_d; return ok; }")
  (c-declare "static int32_t kont_linear_mps_bench_real_model_f64_shim(const kont_model_t *m, uint32_t B, uint32_t iters, ___SCMOBJ out_f64) { double mps_ms = 0.0, audit_ms = 0.0; float max_d = 0.0f; uint64_t ext_n = 0ULL; int32_t ok = kont_linear_mps_bench_real_model(m, B, iters, &mps_ms, &audit_ms, &max_d, &ext_n); double *o = ___CAST(double *, ___BODY_AS(out_f64, ___tF64VECTOR)); o[0] = mps_ms; o[1] = audit_ms; o[2] = (double)max_d; o[3] = (double)ext_n; return ok; }")
  (c-declare "static double kont_bench_hybrid_ssm_spec_ms_shim(const char *b, int32_t dt, uint32_t w, uint32_t ctx, uint32_t steps, ___SCMOBJ meta_s32) {
    int32_t *mp = ___CAST(int32_t *, ___BODY_AS(meta_s32, ___tS32VECTOR));
    int32_t acc = 0, pok = 0;
    double ms = kont_bench_hybrid_ssm_spec_ms(b, dt, w, ctx, steps, &acc, &pok);
    mp[0] = acc; mp[1] = pok;
    return ms;
  }")
  (c-declare "static double kont_bench_hybrid_ssm_simd_lineage_ms_shim(const char *b, int32_t mode, uint32_t B, uint32_t ctx, uint32_t iters, ___SCMOBJ out_u64) {
    uint64_t saved = 0ULL;
    double ms = kont_bench_hybrid_ssm_simd_lineage_ms(b, mode, B, ctx, iters, &saved);
    uint64_t *op = ___CAST(uint64_t *, ___BODY_AS(out_u64, ___tU64VECTOR));
    op[0] = saved;
    return ms;
  }")
  (c-declare "static int32_t kont_ptq1_quantize_dequant_f32_shim(___SCMOBJ src_v, ___SCMOBJ pkt_v, ___SCMOBJ deq_v, uint32_t n) {
    const float *sp = ___CAST(const float *, ___BODY_AS(src_v, ___tF32VECTOR));
    uint8_t *pp     = ___CAST(uint8_t *,     ___BODY_AS(pkt_v, ___tU8VECTOR));
    float *dp       = ___CAST(float *,       ___BODY_AS(deq_v, ___tF32VECTOR));
    return kont_ptq1_quantize_dequant_f32(sp, pp, dp, n);
  }")
  (c-declare "static int32_t kont_mxfp4_quantize_dequant_f32_shim(___SCMOBJ src_v, ___SCMOBJ pkt_v, ___SCMOBJ deq_v, uint32_t nb) {
    const float *sp = ___CAST(const float *, ___BODY_AS(src_v, ___tF32VECTOR));
    uint8_t *pp     = ___CAST(uint8_t *,     ___BODY_AS(pkt_v, ___tU8VECTOR));
    float *dp       = ___CAST(float *,       ___BODY_AS(deq_v, ___tF32VECTOR));
    return kont_mxfp4_quantize_dequant_f32(sp, pp, dp, nb);
  }")
  (c-declare "static int32_t kont_q8_0_kv_quantize_dequant_f32_shim(___SCMOBJ src_v, ___SCMOBJ pkt_v, ___SCMOBJ deq_v, uint32_t nb) {
    const float *sp = ___CAST(const float *, ___BODY_AS(src_v, ___tF32VECTOR));
    uint8_t *pp     = ___CAST(uint8_t *,     ___BODY_AS(pkt_v, ___tU8VECTOR));
    float *dp       = ___CAST(float *,       ___BODY_AS(deq_v, ___tF32VECTOR));
    return kont_q8_0_kv_quantize_dequant_f32(sp, pp, dp, nb);
  }")
  (c-declare "static int32_t kont_fp8_e4m3_pack_dequant_f32_shim(___SCMOBJ src_v, ___SCMOBJ pkt_v, ___SCMOBJ deq_v, uint32_t n) {
    const float *sp = ___CAST(const float *, ___BODY_AS(src_v, ___tF32VECTOR));
    uint8_t *pp     = ___CAST(uint8_t *,     ___BODY_AS(pkt_v, ___tU8VECTOR));
    float *dp       = ___CAST(float *,       ___BODY_AS(deq_v, ___tF32VECTOR));
    return kont_fp8_e4m3_pack_dequant_f32(sp, pp, dp, n);
  }")
  (c-declare "static int32_t kont_fp8_e4m3_dequant_u8_f32_shim(___SCMOBJ src_v, ___SCMOBJ deq_v, uint32_t n) {
    const uint8_t *sp = ___CAST(const uint8_t *, ___BODY_AS(src_v, ___tU8VECTOR));
    float *dp         = ___CAST(float *,         ___BODY_AS(deq_v, ___tF32VECTOR));
    return kont_fp8_e4m3_dequant_u8_f32(sp, dp, n);
  }")
  (c-declare "static int32_t kont_fp8_2d_block_matvec_f32_shim(___SCMOBJ w_v, ___SCMOBJ s_v, ___SCMOBJ x_v, ___SCMOBJ y_v, uint32_t rows, uint32_t cols, uint32_t br, uint32_t bc) {
    const uint8_t *wp = ___CAST(const uint8_t *, ___BODY_AS(w_v, ___tU8VECTOR));
    const float *sp   = ___CAST(const float *,   ___BODY_AS(s_v, ___tF32VECTOR));
    const float *xp   = ___CAST(const float *,   ___BODY_AS(x_v, ___tF32VECTOR));
    float *yp         = ___CAST(float *,         ___BODY_AS(y_v, ___tF32VECTOR));
    return kont_fp8_2d_block_matvec_f32(wp, sp, xp, yp, rows, cols, br, bc);
  }")
  (c-declare "static int32_t kont_prefix_block_hashes_s32_shim(___SCMOBJ tok_v, uint32_t n_toks, uint32_t tpb, uint64_t salt, ___SCMOBJ out_v, uint32_t out_off) {
    const int32_t *tp = ___CAST(const int32_t *, ___BODY_AS(tok_v, ___tS32VECTOR));
    uint64_t *op      = ___CAST(uint64_t *,      ___BODY_AS(out_v, ___tU64VECTOR));
    return kont_prefix_block_hashes_s32(tp, n_toks, tpb, salt, op + out_off);
  }")
  (c-declare "static int32_t kont_core_ops_eval_f32_shim(uint32_t op, ___SCMOBJ a_v, ___SCMOBJ b_v, ___SCMOBJ o_v, uint32_t n, uint32_t rdim, uint32_t pos, float param) {
    const float *ap = ___CAST(const float *, ___BODY_AS(a_v, ___tF32VECTOR));
    const float *bp = ___CAST(const float *, ___BODY_AS(b_v, ___tF32VECTOR));
    float *op_buf   = ___CAST(float *,       ___BODY_AS(o_v, ___tF32VECTOR));
    return kont_core_ops_eval_f32(op, ap, bp, op_buf, n, rdim, pos, param);
  }")
  (c-declare "static int32_t kont_fwht_f32_shim(___SCMOBJ x_v, ___SCMOBJ s_v, ___SCMOBJ o_v, uint32_t B, uint32_t width, uint32_t block, int32_t inv) {
    const float *xp = ___CAST(const float *, ___BODY_AS(x_v, ___tF32VECTOR));
    const float *sp = ___CAST(const float *, ___BODY_AS(s_v, ___tF32VECTOR));
    float *op       = ___CAST(float *,       ___BODY_AS(o_v, ___tF32VECTOR));
    return kont_fwht_f32(xp, sp, op, B, width, block, inv);
  }")
  (c-declare "static int32_t kont_looped_cd_hidden_eval_f32_shim(___SCMOBJ sf_v, ___SCMOBJ sr_v, ___SCMOBJ o_v, uint32_t B, uint32_t H, float omega, uint32_t rms_m) {
    const float *sf = ___CAST(const float *, ___BODY_AS(sf_v, ___tF32VECTOR));
    const float *sr = ___CAST(const float *, ___BODY_AS(sr_v, ___tF32VECTOR));
    float *op       = ___CAST(float *,       ___BODY_AS(o_v,  ___tF32VECTOR));
    return kont_looped_cd_hidden_eval_f32(sf, sr, op, B, H, omega, rms_m);
  }")
  (c-declare "static int32_t kont_sample_logits_ex_f32_shim(___SCMOBJ lg, uint32_t V, kont_bitset_t *m, ___SCMOBJ h, uint32_t hl, ___SCMOBJ fp_f64, int32_t tk, uint64_t sd, uint32_t st, int32_t tn, ___SCMOBJ bids_s32, ___SCMOBJ bvals_f64, uint32_t blen, ___SCMOBJ mf, ___SCMOBJ ti, ___SCMOBJ tl) {
    const double *fp = ___CAST(const double *, ___BODY_AS(fp_f64, ___tF64VECTOR));
    kont_sampler_cfg_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.temperature = fp[0]; cfg.top_p = fp[1]; cfg.min_p = fp[2];
    cfg.repetition_penalty = fp[3]; cfg.presence_penalty = fp[4]; cfg.frequency_penalty = fp[5];
    cfg.top_k = tk; cfg.seed = sd; cfg.step = st; cfg.top_n = tn;
    cfg.bias_ids = (blen > 0u) ? ___CAST(const int32_t *, ___BODY_AS(bids_s32, ___tS32VECTOR)) : NULL;
    cfg.bias_vals = (blen > 0u) ? ___CAST(const double *, ___BODY_AS(bvals_f64, ___tF64VECTOR)) : NULL;
    cfg.bias_len = blen;
    double clp = 0.0; int32_t tc = 0;
    int32_t r = kont_sample_logits_ex(___CAST(const float *, ___BODY_AS(lg, ___tF32VECTOR)), V, m,
      hl ? ___CAST(const int32_t *, ___BODY_AS(h, ___tS32VECTOR)) : NULL, hl, &cfg, &clp,
      tn > 0 ? ___CAST(int32_t *, ___BODY_AS(ti, ___tS32VECTOR)) : NULL,
      tn > 0 ? ___CAST(double *, ___BODY_AS(tl, ___tF64VECTOR)) : NULL, &tc);
    double *out = ___CAST(double *, ___BODY_AS(mf, ___tF64VECTOR));
    out[0] = clp; out[1] = (double)tc;
    return r;
  }")
  (c-declare "static int32_t kont_tok_encode_s32vec_off_shim(const kont_tokenizer_t *tok, const char *text, ___SCMOBJ s32vec, uint32_t out_off, int32_t cap) {
    if (!tok || !text || cap <= 0) return 0;
    size_t vec_len = (size_t)___S32VECTORSIZE(s32vec);
    if ((size_t)out_off >= vec_len) return 0;
    size_t avail = vec_len - (size_t)out_off;
    int32_t eff_cap = ((size_t)cap > avail) ? (int32_t)avail : cap;
    int32_t *ptr = ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR));
    return kont_tok_encode_into(tok, text, strlen(text), ptr + out_off, eff_cap);
  }")
  (c-declare "static uint32_t kont_bpe_decode_utf8_cp_u8_shim(___SCMOBJ u8vec, uint32_t len) {
    size_t vec_len = (size_t)___U8VECTORSIZE(u8vec);
    uint32_t eff_len = ((size_t)len > vec_len) ? (uint32_t)vec_len : len;
    const uint8_t *ptr = ___CAST(const uint8_t *, ___BODY_AS(u8vec, ___tU8VECTOR));
    return kont_bpe_decode_utf8_cp_packed(ptr, eff_len);
  }")
  (c-declare "static int32_t kont_tok_encode_u8_s32vec_off_shim(const kont_tokenizer_t *tok, ___SCMOBJ u8vec, uint32_t byte_off, uint32_t byte_len, ___SCMOBJ s32vec, uint32_t out_off, int32_t cap) {
    if (!tok || cap <= 0) return 0;
    size_t u8_len = (size_t)___U8VECTORSIZE(u8vec);
    if ((size_t)byte_off > u8_len || (size_t)byte_len > u8_len - (size_t)byte_off) return 0;
    size_t vec_len = (size_t)___S32VECTORSIZE(s32vec);
    if ((size_t)out_off >= vec_len) return 0;
    size_t avail = vec_len - (size_t)out_off;
    int32_t eff_cap = ((size_t)cap > avail) ? (int32_t)avail : cap;
    const char *src = ___CAST(const char *, ___BODY_AS(u8vec, ___tU8VECTOR)) + byte_off;
    int32_t *ptr = ___CAST(int32_t *, ___BODY_AS(s32vec, ___tS32VECTOR));
    return kont_tok_encode_into(tok, src, (size_t)byte_len, ptr + out_off, eff_cap);
  }")
  (c-declare "static uint64_t kont_format_fnv64_span_u8_shim(___SCMOBJ u8vec, uint64_t off, uint64_t len) {
    uint64_t vec_len = (uint64_t)___U8VECTORSIZE(u8vec);
    const uint8_t *ptr = ___CAST(const uint8_t *, ___BODY_AS(u8vec, ___tU8VECTOR));
    return kont_format_fnv64_span(ptr, vec_len, off, len);
  }")
  (c-declare "static int32_t kont_container_check_gguf_align_u64_shim(uint64_t pos, uint64_t alignment, uint64_t file_size, ___SCMOBJ out_u64) {
    uint64_t res = 0ULL;
    int32_t ok = kont_container_check_gguf_align(pos, alignment, file_size, &res);
    if (___U64VECTORSIZE(out_u64) >= 1) {
      ___CAST(uint64_t *, ___BODY_AS(out_u64, ___tU64VECTOR))[0] = res;
    }
    return ok;
  }")
  (c-declare "static int32_t kont_container_check_fp8_block_size_u32_shim(const char *cfg_json, ___SCMOBJ out_u32) {
    uint32_t br = 0u, bc = 0u;
    int32_t ok = kont_container_check_fp8_block_size(cfg_json, &br, &bc);
    if (___U32VECTORSIZE(out_u32) >= 2) {
      uint32_t *op = ___CAST(uint32_t *, ___BODY_AS(out_u32, ___tU32VECTOR));
      op[0] = br;
      op[1] = bc;
    }
    return ok;
  }")
  (c-declare "static int32_t kont_lineage_build_plan_flat_shim(___SCMOBJ pt_s32, ___SCMOBJ pos_u32, uint32_t B, uint32_t max_blks, uint32_t tpb, ___SCMOBJ out_rows_u32, ___SCMOBJ out_sh_u32, ___SCMOBJ meta_u64) {
    if (___S32VECTORSIZE(pt_s32) < (___SIZE_TS)B * max_blks ||
        ___U32VECTORSIZE(pos_u32) < (___SIZE_TS)B ||
        ___U32VECTORSIZE(out_rows_u32) < 512 ||
        ___U32VECTORSIZE(out_sh_u32) < 64 ||
        ___U64VECTORSIZE(meta_u64) < 3) return 0;
    const int32_t  *pt  = ___CAST(const int32_t *,  ___BODY_AS(pt_s32,       ___tS32VECTOR));
    const uint32_t *pos = ___CAST(const uint32_t *, ___BODY_AS(pos_u32,      ___tU32VECTOR));
    uint32_t *rows      = ___CAST(uint32_t *,       ___BODY_AS(out_rows_u32, ___tU32VECTOR));
    uint32_t *sh        = ___CAST(uint32_t *,       ___BODY_AS(out_sh_u32,   ___tU32VECTOR));
    uint64_t *meta      = ___CAST(uint64_t *,       ___BODY_AS(meta_u64,     ___tU64VECTOR));
    uint32_t tg_rows = 0u, n_groups = 0u;
    uint64_t saved = 0ULL;
    int32_t active = kont_lineage_build_plan_flat(pt, pos, B, max_blks, tpb, rows, sh, &tg_rows, &n_groups, &saved);
    meta[0] = (uint64_t)tg_rows;
    meta[1] = (uint64_t)n_groups;
    meta[2] = saved;
    return active;
  }")
  (c-declare "static int32_t kont_plas_step_arrays_shim(uint32_t n_progs, ___SCMOBJ act_s32, ___SCMOBJ pid_u32, ___SCMOBJ att_u32, ___SCMOBJ rem_u32, ___SCMOBJ arr_u64, uint32_t budget, int32_t use_plas, ___SCMOBJ out_u32, uint32_t out_off, uint32_t out_cap) {
    if (n_progs == 0u || out_cap == 0u) return 0;
    if ((size_t)___S32VECTORSIZE(act_s32) < (size_t)n_progs ||
        (size_t)___U32VECTORSIZE(pid_u32) < (size_t)n_progs ||
        (size_t)___U32VECTORSIZE(att_u32) < (size_t)n_progs ||
        (size_t)___U32VECTORSIZE(rem_u32) < (size_t)n_progs ||
        (size_t)___U64VECTORSIZE(arr_u64) < (size_t)n_progs) return 0;
    size_t out_len = (size_t)___U32VECTORSIZE(out_u32);
    if ((size_t)out_off >= out_len) return 0;
    size_t avail = out_len - (size_t)out_off;
    uint32_t eff_cap = ((size_t)out_cap > avail) ? (uint32_t)avail : out_cap;
    return kont_plas_step_arrays(
      n_progs,
      ___CAST(int32_t *,        ___BODY_AS(act_s32, ___tS32VECTOR)),
      ___CAST(const uint32_t *, ___BODY_AS(pid_u32, ___tU32VECTOR)),
      ___CAST(uint32_t *,       ___BODY_AS(att_u32, ___tU32VECTOR)),
      ___CAST(uint32_t *,       ___BODY_AS(rem_u32, ___tU32VECTOR)),
      ___CAST(const uint64_t *, ___BODY_AS(arr_u64, ___tU64VECTOR)),
      budget, use_plas,
      ___CAST(uint32_t *, ___BODY_AS(out_u32, ___tU32VECTOR)) + out_off,
      eff_cap);
  }")
  (c-declare "static int32_t kont_dtype_supports_0ulp_int_shim(int32_t dt) {
    if (dt < 0 || dt >= (int32_t)KONT_DTYPE_COUNT) return 0;
    return kont_dtype_supports_0ulp((kont_dtype_t)dt);
  }")
  (c-declare "static int32_t kont_dtype_quant_mxfp4_rows_f32_shim(___SCMOBJ src_f32, ___SCMOBJ dst_u8, uint32_t row_lo, uint32_t row_hi, uint32_t cols) {
    if (row_lo > row_hi || cols == 0u || (cols & 31u) != 0u) return 0;
    size_t need_f32 = (size_t)row_hi * (size_t)cols;
    size_t need_u8  = (size_t)row_hi * (size_t)(cols / 32u) * 17u;
    if ((size_t)___F32VECTORSIZE(src_f32) < need_f32 ||
        (size_t)___U8VECTORSIZE(dst_u8) < need_u8) return 0;
    return kont_dtype_quant_mxfp4_rows_f32(
      ___CAST(const float *, ___BODY_AS(src_f32, ___tF32VECTOR)),
      ___CAST(uint8_t *,     ___BODY_AS(dst_u8,  ___tU8VECTOR)),
      row_lo, row_hi, cols);
  }")
  (c-declare "static int32_t kont_dtype_dequant_rows_f32_shim(int32_t dt, ___SCMOBJ src_u8, ___SCMOBJ dst_f32, uint32_t row_lo, uint32_t row_hi, uint32_t cols) {
    if (row_lo > row_hi || cols == 0u) return 0;
    if (row_lo == row_hi) {
      return kont_dtype_dequant_rows_f32(
        dt,
        ___CAST(const uint8_t *, ___BODY_AS(src_u8,  ___tU8VECTOR)),
        ___CAST(float *,         ___BODY_AS(dst_f32, ___tF32VECTOR)),
        row_lo, row_hi, cols);
    }
    uint64_t need_u8 = kont_dtype_matrix_bytes_u64(dt, row_hi, cols);
    size_t need_f32  = (size_t)row_hi * (size_t)cols;
    if (need_u8 == 0ULL ||
        (uint64_t)___U8VECTORSIZE(src_u8) < need_u8 ||
        (size_t)___F32VECTORSIZE(dst_f32) < need_f32) return 0;
    return kont_dtype_dequant_rows_f32(
      dt,
      ___CAST(const uint8_t *, ___BODY_AS(src_u8,  ___tU8VECTOR)),
      ___CAST(float *,         ___BODY_AS(dst_f32, ___tF32VECTOR)),
      row_lo, row_hi, cols);
  }")

  (c-define-type kont_model_t "kont_model_t")
  (c-define-type kont_model_t* (pointer kont_model_t))
  (c-define-type kont_bitset_t "kont_bitset_t")
  (c-define-type kont_bitset_t* (pointer kont_bitset_t))
  (c-define-type kont_tokenizer_t "kont_tokenizer_t")
  (c-define-type kont_tokenizer_t* (pointer kont_tokenizer_t))

  (namespace ("tao3k/kontinuum/csrc/ffi-verify#"
              c-kont-backend-verify-0ulp
              c-kont-backend-bench-bitset-152k
              c-kont-verify-safetensors-roundtrip
              c-kont-verify-gguf-roundtrip
              c-kont-verify-qwen3-qk-norm-parity
              c-kont-verify-multiarch-qwen3-llama3-0ulp
              c-kont-verify-kv-quant-0ulp
              c-kont-verify-mla-moe-0ulp
              c-kont-verify-mla-moe-gguf-0ulp
              c-kont-verify-mla-moe-safetensors-0ulp
              c-kont-verify-fp8-block-scale-0ulp
              c-kont-bench-mla-moe-ms
              c-kont-emit-mla-moe-e2e-fixture
              c-kont-emit-multiarch-e2e-fixture
              c-kont-verify-hybrid-ssm-0ulp
              c-kont-verify-hybrid-ssm-gguf-0ulp
              c-kont-verify-hybrid-ssm-spec-0ulp
              c-kont-verify-hybrid-ssm-safetensors-0ulp
              c-kont-verify-hybrid-ssm-fp8-block-0ulp
              c-kont-verify-hybrid-ssm-simd-lineage-0ulp
              c-kont-bench-hybrid-ssm-spec-ms
              c-kont-bench-hybrid-ssm-simd-lineage-ms
              c-kont-emit-hybrid-ssm-e2e-fixture
              c-kont-emit-hybrid-ssm-fp8-block-e2e-fixture
              c-kont-verify-mxfp4-e2e-0ulp
              c-kont-emit-mxfp4-e2e-fixture
              c-kont-verify-looped-ptq1-0ulp
  c-kont-verify-looped-self-spec-0ulp
              c-kont-bench-ptq1-gemm-gbs
              c-kont-ptq1-quantize-dequant-f32
              c-kont-mxfp4-quantize-dequant-f32
              c-kont-q8-0-kv-quantize-dequant-f32
              c-kont-fp8-e4m3-pack-dequant-f32
              c-kont-fp8-e4m3-dequant-u8-f32
              c-kont-fp8-2d-block-matvec-f32
              c-kont-prefix-block-hashes-s32
              c-kont-core-ops-eval-f32
              c-kont-fwht-f32
              c-kont-looped-cd-hidden-eval-f32
              c-kont-sample-logits-ex-f32
              c-kont-tok-create-synthetic-bpe
              c-kont-tok-encode-into-s32-off
              c-kont-tok-encode-u8-into-s32-off
              c-kont-bpe-decode-utf8-cp
              c-kont-st-hdr-bounds-valid
              c-kont-st-shard-filename-safe
              c-kont-gguf-align-up-checked
              c-kont-format-fnv64-span-u8
              c-kont-container-check-st-header
              c-kont-container-check-st-shard-name
              c-kont-container-check-gguf-align
              c-kont-container-check-fp8-block-size
              c-kont-container-check-mxfp4-pair
              c-kont-lineage-build-plan-flat
              c-kont-plas-step-arrays
              c-kont-dtype-matrix-bytes
              c-kont-dtype-supports-0ulp
              c-kont-dtype-quant-mxfp4-rows-f32
              c-kont-dtype-dequant-rows-f32
              c-kont-verify-selective-logits-0ulp
              c-kont-verify-dual-slot-logits-overlap-0ulp
              c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch
              c-kont-verify-two-tier-offload-0ulp
              c-kont-verify-async-prefetch-0ulp
              c-kont-verify-cow-tree-decode
              c-kont-verify-partial-block-cow-isolation
              c-kont-linear-backend-self-test
              c-kont-linear-mps-verify-and-bench-f64
              c-kont-linear-mps-bench-real-model-f64
              c-kont-model-spec-self-test
              c-kont-verify-lineage-gqa-0ulp
              c-kont-verify-coalesced-spec-batch-parity
              c-kont-verify-spec-coexec-dfa-sampling-0ulp
              c-kont-verify-speculative-cow-parity
              c-kont-verify-speculative-tree-cow-parity
              c-kont-verify-fused-swiglu-0ulp
              c-kont-verify-fused-qkv-0ulp
              c-kont-verify-q4-lm-head-vec4-0ulp
              c-kont-verify-ext-quant-tiled-0ulp
              c-kont-verify-lineage-pool-isolation-and-0ulp))

  (define c-kont-backend-verify-0ulp (c-lambda (nonnull-char-string int32 int32 unsigned-int32 unsigned-int32) int32 "kont_backend_verify_0ulp"))
  (define c-kont-backend-bench-bitset-152k (c-lambda (nonnull-char-string unsigned-int32 unsigned-int32) unsigned-int64 "kont_backend_bench_bitset_152k"))
  (define c-kont-verify-safetensors-roundtrip (c-lambda (nonnull-char-string) int32 "kont_verify_safetensors_roundtrip"))
  (define c-kont-verify-gguf-roundtrip (c-lambda (nonnull-char-string int32) int32 "kont_verify_gguf_roundtrip"))
  (define c-kont-verify-qwen3-qk-norm-parity (c-lambda (nonnull-char-string) int32 "kont_verify_qwen3_qk_norm_parity"))
  (define c-kont-verify-multiarch-qwen3-llama3-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_multiarch_qwen3_llama3_0ulp"))
  (define c-kont-verify-kv-quant-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_kv_quant_0ulp"))
  (define c-kont-verify-mla-moe-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_mla_moe_0ulp"))
  (define c-kont-verify-mla-moe-gguf-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_mla_moe_gguf_0ulp"))
  (define c-kont-verify-mla-moe-safetensors-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_mla_moe_safetensors_0ulp"))
  (define c-kont-verify-fp8-block-scale-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_fp8_block_scale_0ulp"))
  (define c-kont-bench-mla-moe-ms (c-lambda (nonnull-char-string int32 int32 unsigned-int32) double "kont_bench_mla_moe_ms"))
  (define c-kont-emit-mla-moe-e2e-fixture (c-lambda (nonnull-char-string nonnull-char-string int32) int32 "kont_emit_mla_moe_e2e_fixture"))
  (define c-kont-emit-multiarch-e2e-fixture (c-lambda (nonnull-char-string nonnull-char-string int32) int32 "kont_emit_multiarch_e2e_fixture"))
  (define c-kont-verify-hybrid-ssm-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_0ulp"))
  (define c-kont-verify-hybrid-ssm-gguf-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_gguf_0ulp"))
  (define c-kont-verify-hybrid-ssm-spec-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_spec_0ulp"))
  (define c-kont-verify-hybrid-ssm-safetensors-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_safetensors_0ulp"))
  (define c-kont-verify-hybrid-ssm-fp8-block-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_fp8_block_0ulp"))
  (define c-kont-verify-hybrid-ssm-simd-lineage-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_hybrid_ssm_simd_lineage_0ulp"))
  (define c-kont-bench-hybrid-ssm-spec-ms (c-lambda (nonnull-char-string int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) double "kont_bench_hybrid_ssm_spec_ms_shim"))
  (define c-kont-bench-hybrid-ssm-simd-lineage-ms (c-lambda (nonnull-char-string int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) double "kont_bench_hybrid_ssm_simd_lineage_ms_shim"))
  (define c-kont-emit-hybrid-ssm-e2e-fixture (c-lambda (nonnull-char-string int32) int32 "kont_emit_hybrid_ssm_e2e_fixture"))
  (define c-kont-emit-hybrid-ssm-fp8-block-e2e-fixture (c-lambda (nonnull-char-string unsigned-int32 unsigned-int32 int32 int32) int32 "kont_emit_hybrid_ssm_fp8_block_e2e_fixture"))
  (define c-kont-verify-mxfp4-e2e-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_mxfp4_e2e_0ulp"))
  (define c-kont-emit-mxfp4-e2e-fixture (c-lambda (nonnull-char-string int32) int32 "kont_emit_mxfp4_e2e_fixture"))
  (define c-kont-verify-looped-ptq1-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_looped_ptq1_0ulp"))
  (define c-kont-verify-looped-self-spec-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_looped_self_spec_0ulp"))
  (define c-kont-bench-ptq1-gemm-gbs (c-lambda (nonnull-char-string int32 unsigned-int32 unsigned-int32 unsigned-int32) double "kont_bench_ptq1_gemm_gbs"))
  (define c-kont-ptq1-quantize-dequant-f32 (c-lambda (scheme-object scheme-object scheme-object unsigned-int32) int32 "kont_ptq1_quantize_dequant_f32_shim"))
  (define c-kont-mxfp4-quantize-dequant-f32 (c-lambda (scheme-object scheme-object scheme-object unsigned-int32) int32 "kont_mxfp4_quantize_dequant_f32_shim"))
  (define c-kont-q8-0-kv-quantize-dequant-f32 (c-lambda (scheme-object scheme-object scheme-object unsigned-int32) int32 "kont_q8_0_kv_quantize_dequant_f32_shim"))
  (define c-kont-fp8-e4m3-pack-dequant-f32 (c-lambda (scheme-object scheme-object scheme-object unsigned-int32) int32 "kont_fp8_e4m3_pack_dequant_f32_shim"))
  (define c-kont-fp8-e4m3-dequant-u8-f32 (c-lambda (scheme-object scheme-object unsigned-int32) int32 "kont_fp8_e4m3_dequant_u8_f32_shim"))
  (define c-kont-fp8-2d-block-matvec-f32 (c-lambda (scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_fp8_2d_block_matvec_f32_shim"))
  (define c-kont-prefix-block-hashes-s32 (c-lambda (scheme-object unsigned-int32 unsigned-int32 unsigned-int64 scheme-object unsigned-int32) int32 "kont_prefix_block_hashes_s32_shim"))
  (define c-kont-core-ops-eval-f32 (c-lambda (unsigned-int32 scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 float32) int32 "kont_core_ops_eval_f32_shim"))
  (define c-kont-fwht-f32 (c-lambda (scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 int32) int32 "kont_fwht_f32_shim"))
  (define c-kont-looped-cd-hidden-eval-f32 (c-lambda (scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 float32 unsigned-int32) int32 "kont_looped_cd_hidden_eval_f32_shim"))
  (define c-kont-sample-logits-ex-f32 (c-lambda (scheme-object unsigned-int32 kont_bitset_t* scheme-object unsigned-int32 scheme-object int32 unsigned-int64 unsigned-int32 int32 scheme-object scheme-object unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_sample_logits_ex_f32_shim"))
  (define c-kont-tok-create-synthetic-bpe (c-lambda () kont_tokenizer_t* "kont_tok_create_synthetic_bpe"))
  (define c-kont-tok-encode-into-s32-off (c-lambda (kont_tokenizer_t* UTF-8-string scheme-object unsigned-int32 int32) int32 "kont_tok_encode_s32vec_off_shim"))
  (define c-kont-tok-encode-u8-into-s32-off (c-lambda (kont_tokenizer_t* scheme-object unsigned-int32 unsigned-int32 scheme-object unsigned-int32 int32) int32 "kont_tok_encode_u8_s32vec_off_shim"))
  (define c-kont-bpe-decode-utf8-cp (c-lambda (scheme-object unsigned-int32) unsigned-int32 "kont_bpe_decode_utf8_cp_u8_shim"))
  (define c-kont-st-hdr-bounds-valid (c-lambda (unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_st_hdr_bounds_valid"))
  (define c-kont-st-shard-filename-safe (c-lambda (nonnull-char-string) int32 "kont_st_shard_filename_safe"))
  (define c-kont-gguf-align-up-checked (c-lambda (unsigned-int64 unsigned-int64 unsigned-int64) int64 "kont_gguf_align_up_checked"))
  (define c-kont-format-fnv64-span-u8 (c-lambda (scheme-object unsigned-int64 unsigned-int64) unsigned-int64 "kont_format_fnv64_span_u8_shim"))
  (define c-kont-container-check-st-header (c-lambda (unsigned-int64 unsigned-int64) int32 "kont_container_check_st_header"))
  (define c-kont-container-check-st-shard-name (c-lambda (UTF-8-string) int32 "kont_container_check_st_shard_name"))
  (define c-kont-container-check-gguf-align (c-lambda (unsigned-int64 unsigned-int64 unsigned-int64 scheme-object) int32 "kont_container_check_gguf_align_u64_shim"))
  (define c-kont-container-check-fp8-block-size (c-lambda (UTF-8-string scheme-object) int32 "kont_container_check_fp8_block_size_u32_shim"))
  (define c-kont-container-check-mxfp4-pair (c-lambda (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32) int32 "kont_container_check_mxfp4_pair"))
  (define c-kont-lineage-build-plan-flat (c-lambda (scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_lineage_build_plan_flat_shim"))
  (define c-kont-plas-step-arrays (c-lambda (unsigned-int32 scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 int32 scheme-object unsigned-int32 unsigned-int32) int32 "kont_plas_step_arrays_shim"))
  (define c-kont-dtype-matrix-bytes (c-lambda (int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_dtype_matrix_bytes_u64"))
  (define c-kont-dtype-supports-0ulp (c-lambda (int32) int32 "kont_dtype_supports_0ulp_int_shim"))
  (define c-kont-dtype-quant-mxfp4-rows-f32 (c-lambda (scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_dtype_quant_mxfp4_rows_f32_shim"))
  (define c-kont-dtype-dequant-rows-f32 (c-lambda (int32 scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_dtype_dequant_rows_f32_shim"))
  (define c-kont-verify-selective-logits-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_selective_logits_0ulp"))
  (define c-kont-verify-dual-slot-logits-overlap-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_dual_slot_logits_overlap_0ulp"))
  (define c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch (c-lambda (nonnull-char-string) int32 "kont_verify_adaptive_chunk_0ulp_and_lazy_scratch"))
  (define c-kont-verify-two-tier-offload-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_two_tier_offload_0ulp"))
  (define c-kont-verify-async-prefetch-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_async_prefetch_0ulp"))
  (define c-kont-verify-cow-tree-decode (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_cow_tree_decode"))
  (define c-kont-verify-partial-block-cow-isolation (c-lambda () int32 "kont_verify_partial_block_cow_isolation"))
  (define c-kont-linear-backend-self-test (c-lambda () int32 "kont_linear_backend_self_test"))
  (define c-kont-linear-mps-verify-and-bench-f64 (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) int32 "kont_linear_mps_verify_and_bench_f64_shim"))
  (define c-kont-linear-mps-bench-real-model-f64 (c-lambda (kont_model_t* unsigned-int32 unsigned-int32 scheme-object) int32 "kont_linear_mps_bench_real_model_f64_shim"))
  (define c-kont-model-spec-self-test (c-lambda () int32 "kont_model_spec_self_test"))
  (define c-kont-verify-lineage-gqa-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_lineage_gqa_0ulp"))
  (define c-kont-verify-coalesced-spec-batch-parity (c-lambda (nonnull-char-string int32) int32 "kont_verify_coalesced_spec_batch_parity"))
  (define c-kont-verify-spec-coexec-dfa-sampling-0ulp (c-lambda (nonnull-char-string int32) int32 "kont_verify_spec_coexec_dfa_sampling_0ulp"))
  (define c-kont-verify-speculative-cow-parity (c-lambda (nonnull-char-string int32) int32 "kont_verify_speculative_cow_parity"))
  (define c-kont-verify-speculative-tree-cow-parity (c-lambda (nonnull-char-string int32) int32 "kont_verify_speculative_tree_cow_parity"))
  (define c-kont-verify-fused-swiglu-0ulp (c-lambda (int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_fused_swiglu_0ulp"))
  (define c-kont-verify-fused-qkv-0ulp (c-lambda (int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_fused_qkv_0ulp"))
  (define c-kont-verify-q4-lm-head-vec4-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_q4_lm_head_vec4_0ulp"))
  (define c-kont-verify-ext-quant-tiled-0ulp (c-lambda () int32 "kont_verify_ext_quant_tiled_0ulp"))
  (define c-kont-verify-lineage-pool-isolation-and-0ulp (c-lambda (nonnull-char-string) int32 "kont_verify_lineage_pool_isolation_and_0ulp")))
