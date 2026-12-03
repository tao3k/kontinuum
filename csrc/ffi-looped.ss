;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Wave B1/B2 Zero-Copy mmap Weights, Decoupled O(1) COW Hybrid-SSM Pool,
;;; Idle GPU Memory Reclaim, Looped Self-Speculation, Dynamic Recurrent Depth
;;; & Optional MTP Head FFI bindings.
;;; Re-exported transparently by `:tao3k/kontinuum/csrc/ffi`.

(export
  ;; Wave B1: Zero-Copy mmap Metal Weights, Decoupled SSM Pool & Idle GPU Reclaim
  c-kont-model-set-weight-mem-mode
  c-kont-model-weight-mem-mode
  c-kont-model-mmap-bytes
  c-kont-model-set-ssm-pool-config
  c-kont-model-ssm-pool-slot-bytes
  c-kont-model-ssm-state-mode
  c-kont-model-ssm-decoupled
  c-kont-engine-reclaim-idle-gpu-mem
  ;; Wave B2: Looped Self-Speculation, Dynamic Recurrent Depth & Optional MTP
  c-kont-model-has-mtp-head
  c-kont-engine-row-confidence-f32
  c-kont-engine-looped-self-spec-s32
  c-kont-engine-dynamic-depth-s32
  ;; Wave B3: Zero-Copy Q2T mmap Sidecar & Prelude+Core0 Skip Telemetry
  c-kont-engine-q2t-mmap-bytes
  c-kont-batch-looped-prelude-skips
  ;; Leverage 2: Unbounded Scheme Plan Bytecode & Layer-4 External Attention Provider ABI
  c-kont-engine-install-plan-bytecode-u32
  c-kont-engine-active-plan-digest
  c-kont-engine-active-plan-op-count
  c-kont-engine-active-plan-scheme-owned
  c-kont-engine-active-plan-ext-provider-ops
  c-kont-engine-active-plan-unrolled-layers
  c-kont-engine-active-plan-fused-saved-ops
  c-kont-plan-bytecode-self-test
  c-kont-attn-active-provider-name
  c-kont-attn-provider-self-test
  ;; Stage III: Layer-4 Dynamic Shared-Library Provider Plugin ABI
  c-kont-provider-load-plugin-so
  c-kont-provider-load-plugin-list
  c-kont-provider-unload-all-plugins
  c-kont-provider-loaded-plugin-count
  c-kont-provider-loaded-plugin-name
  c-kont-linear-cuda-cublaslt-register-dynamic
  c-kont-provider-plugin-self-test)

(extern
  c-kont-model-set-weight-mem-mode
  c-kont-model-weight-mem-mode
  c-kont-model-mmap-bytes
  c-kont-model-set-ssm-pool-config
  c-kont-model-ssm-pool-slot-bytes
  c-kont-model-ssm-state-mode
  c-kont-model-ssm-decoupled
  c-kont-engine-reclaim-idle-gpu-mem
  c-kont-model-has-mtp-head
  c-kont-engine-row-confidence-f32
  c-kont-engine-looped-self-spec-s32
  c-kont-engine-dynamic-depth-s32
  c-kont-engine-q2t-mmap-bytes
  c-kont-batch-looped-prelude-skips
  c-kont-engine-install-plan-bytecode-u32
  c-kont-engine-active-plan-digest
  c-kont-engine-active-plan-op-count
  c-kont-engine-active-plan-scheme-owned
  c-kont-engine-active-plan-ext-provider-ops
  c-kont-engine-active-plan-unrolled-layers
  c-kont-engine-active-plan-fused-saved-ops
  c-kont-plan-bytecode-self-test
  c-kont-attn-active-provider-name
  c-kont-attn-provider-self-test
  ;; Stage III: Layer-4 Dynamic Shared-Library Provider Plugin ABI
  c-kont-provider-load-plugin-so
  c-kont-provider-load-plugin-list
  c-kont-provider-unload-all-plugins
  c-kont-provider-loaded-plugin-count
  c-kont-provider-loaded-plugin-name
  c-kont-linear-cuda-cublaslt-register-dynamic
  c-kont-provider-plugin-self-test)

(begin-foreign
  (c-declare "#include \"kont_abi.h\"")
  (c-declare "#include \"kont_linear_backend.h\"")
  (c-declare "#include \"kont_plan_bytecode.h\"")
  (c-declare "#include \"kont_provider_plugin.h\"")
  (c-declare "#include <stdint.h>")

  (c-define-type kont_seq_t "kont_seq_t")
  (c-define-type kont_seq_t* (pointer kont_seq_t))
  (c-define-type kont_model_t "kont_model_t")
  (c-define-type kont_model_t* (pointer kont_model_t))
  (c-define-type kont_batch_ctx_t "kont_batch_ctx_t")
  (c-define-type kont_batch_ctx_t* (pointer kont_batch_ctx_t))
  (c-define-type kont_engine_t "kont_engine_t")
  (c-define-type kont_engine_t* (pointer kont_engine_t))

  (c-declare "static int32_t kont_engine_row_confidence_f32_shim(const kont_engine_t *eng, uint32_t row, ___SCMOBJ out_f32) {
    int32_t top1 = -1; float p1 = 0.0f, mg = 0.0f, ent = 0.0f;
    int32_t ok = kont_engine_row_confidence_f32(eng, row, &top1, &p1, &mg, &ent);
    float *o = ___CAST(float *, ___BODY_AS(out_f32, ___tF32VECTOR));
    o[0] = (float)top1; o[1] = p1; o[2] = mg; o[3] = ent;
    return ok;
  }")
  (c-declare "static int32_t kont_engine_looped_self_spec_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos, int32_t cur_tok, uint32_t dp, uint32_t dw, float min_mg, ___SCMOBJ pf_s32, uint32_t pf_len, int32_t det, ___SCMOBJ acc_s32, ___SCMOBJ dr_u32) {
    const int32_t *pf = (pf_len > 0u && pf_s32 != ___FAL) ? ___CAST(const int32_t *, ___BODY_AS(pf_s32, ___tS32VECTOR)) : NULL;
    uint32_t drafted = 0u;
    int32_t n = kont_engine_looped_self_spec_step(eng, bc, seq, pos, cur_tok, dp, dw, min_mg, pf, pf_len, NULL, det, ___CAST(int32_t *, ___BODY_AS(acc_s32, ___tS32VECTOR)), &drafted);
    ___CAST(uint32_t *, ___BODY_AS(dr_u32, ___tU32VECTOR))[0] = drafted;
    return n;
  }")
  (c-declare "static int32_t kont_engine_dynamic_depth_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos, int32_t cur_tok, uint32_t tp, uint32_t win, float mg_th, float pr_th, int32_t det, ___SCMOBJ out_s32, ___SCMOBJ meta_u32, ___SCMOBJ mg_f32) {
    uint32_t used = 1u, esc = 0u; float min_m = 0.0f;
    int32_t n = kont_engine_dynamic_depth_step(eng, bc, seq, pos, cur_tok, tp, win, mg_th, pr_th, NULL, det, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)), &used, &esc, &min_m);
    uint32_t *mu = ___CAST(uint32_t *, ___BODY_AS(meta_u32, ___tU32VECTOR));
    mu[0] = used; mu[1] = esc;
    ___CAST(float *, ___BODY_AS(mg_f32, ___tF32VECTOR))[0] = min_m;
    return n;
  }")
  (c-declare "static int32_t kont_engine_install_plan_bytecode_u32_shim(kont_engine_t *eng, int32_t regime, int32_t req0, ___SCMOBJ words_u32, uint32_t op_count, uint32_t n_layers, uint32_t gen, uint32_t saved_ops, uint64_t expected_digest) {
    const uint32_t *w = ___CAST(const uint32_t *, ___BODY_AS(words_u32, ___tU32VECTOR));
    return kont_engine_install_plan_bytecode(eng, regime, req0, w, op_count, n_layers, gen, saved_ops, expected_digest);
  }")
  (c-declare "static char *kont_attn_active_provider_name_shim(const char *b, const char *m, uint32_t ak, uint32_t kvdt) {
    return (char *)kont_attn_active_provider_name(b, m, ak, kvdt);
  }")
  (c-declare "static char *kont_provider_loaded_plugin_name_shim(uint32_t idx) {
    return (char *)kont_provider_loaded_plugin_name(idx);
  }")

  (namespace ("tao3k/kontinuum/csrc/ffi-looped#"
              c-kont-model-set-weight-mem-mode
              c-kont-model-weight-mem-mode
              c-kont-model-mmap-bytes
              c-kont-model-set-ssm-pool-config
              c-kont-model-ssm-pool-slot-bytes
              c-kont-model-ssm-state-mode
              c-kont-model-ssm-decoupled
              c-kont-engine-reclaim-idle-gpu-mem
              c-kont-model-has-mtp-head
              c-kont-engine-row-confidence-f32
              c-kont-engine-looped-self-spec-s32
              c-kont-engine-dynamic-depth-s32
              c-kont-engine-q2t-mmap-bytes
              c-kont-batch-looped-prelude-skips
              c-kont-engine-install-plan-bytecode-u32
              c-kont-engine-active-plan-digest
              c-kont-engine-active-plan-op-count
              c-kont-engine-active-plan-scheme-owned
              c-kont-engine-active-plan-ext-provider-ops
              c-kont-engine-active-plan-unrolled-layers
              c-kont-engine-active-plan-fused-saved-ops
              c-kont-plan-bytecode-self-test
              c-kont-attn-active-provider-name
              c-kont-attn-provider-self-test
              c-kont-provider-load-plugin-so
              c-kont-provider-load-plugin-list
              c-kont-provider-unload-all-plugins
              c-kont-provider-loaded-plugin-count
              c-kont-provider-loaded-plugin-name
              c-kont-linear-cuda-cublaslt-register-dynamic
              c-kont-provider-plugin-self-test))

  (define c-kont-model-set-weight-mem-mode (c-lambda (kont_model_t* unsigned-int32) int32 "kont_model_set_weight_mem_mode"))
  (define c-kont-model-weight-mem-mode (c-lambda (kont_model_t*) unsigned-int32 "kont_model_weight_mem_mode"))
  (define c-kont-model-mmap-bytes (c-lambda (kont_model_t*) unsigned-int64 "kont_model_mmap_bytes"))
  (define c-kont-model-set-ssm-pool-config (c-lambda (kont_model_t* unsigned-int32 unsigned-int32) int32 "kont_model_set_ssm_pool_config"))
  (define c-kont-model-ssm-pool-slot-bytes (c-lambda (kont_model_t*) unsigned-int32 "kont_model_ssm_pool_slot_bytes"))
  (define c-kont-model-ssm-state-mode (c-lambda (kont_model_t*) unsigned-int32 "kont_model_ssm_state_mode"))
  (define c-kont-model-ssm-decoupled (c-lambda (kont_model_t*) unsigned-int32 "kont_model_ssm_decoupled"))
  (define c-kont-engine-reclaim-idle-gpu-mem (c-lambda (kont_engine_t*) void "kont_engine_reclaim_idle_gpu_mem"))
  (define c-kont-model-has-mtp-head (c-lambda (kont_model_t*) unsigned-int32 "kont_model_has_mtp_head"))
  (define c-kont-engine-row-confidence-f32 (c-lambda (kont_engine_t* unsigned-int32 scheme-object) int32 "kont_engine_row_confidence_f32_shim"))
  (define c-kont-engine-looped-self-spec-s32 (c-lambda (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 unsigned-int32 unsigned-int32 float32 scheme-object unsigned-int32 int32 scheme-object scheme-object) int32 "kont_engine_looped_self_spec_s32_shim"))
  (define c-kont-engine-dynamic-depth-s32 (c-lambda (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 unsigned-int32 unsigned-int32 float32 float32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_dynamic_depth_s32_shim"))
  (define c-kont-engine-q2t-mmap-bytes (c-lambda (kont_engine_t*) unsigned-int64 "kont_engine_q2t_mmap_bytes"))
  (define c-kont-batch-looped-prelude-skips (c-lambda (kont_batch_ctx_t*) unsigned-int64 "kont_batch_looped_prelude_skips"))
  (define c-kont-engine-install-plan-bytecode-u32 (c-lambda (kont_engine_t* int32 int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_engine_install_plan_bytecode_u32_shim"))
  (define c-kont-engine-active-plan-digest (c-lambda (kont_engine_t*) unsigned-int64 "kont_engine_active_plan_digest"))
  (define c-kont-engine-active-plan-op-count (c-lambda (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_op_count"))
  (define c-kont-engine-active-plan-scheme-owned (c-lambda (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_scheme_owned"))
  (define c-kont-engine-active-plan-ext-provider-ops (c-lambda (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_ext_provider_ops"))
  (define c-kont-engine-active-plan-unrolled-layers (c-lambda (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_unrolled_layers"))
  (define c-kont-engine-active-plan-fused-saved-ops (c-lambda (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_fused_saved_ops"))
  (define c-kont-plan-bytecode-self-test (c-lambda () int32 "kont_plan_bytecode_self_test"))
  (define c-kont-attn-active-provider-name (c-lambda (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) nonnull-char-string "kont_attn_active_provider_name_shim"))
  (define c-kont-attn-provider-self-test (c-lambda () int32 "kont_attn_provider_self_test"))
  (define c-kont-provider-load-plugin-so (c-lambda (nonnull-char-string) int32 "kont_provider_load_plugin_so"))
  (define c-kont-provider-load-plugin-list (c-lambda (nonnull-char-string int32) int32 "kont_provider_load_plugin_list"))
  (define c-kont-provider-unload-all-plugins (c-lambda () int32 "kont_provider_unload_all_plugins"))
  (define c-kont-provider-loaded-plugin-count (c-lambda () unsigned-int32 "kont_provider_loaded_plugin_count"))
  (define c-kont-provider-loaded-plugin-name (c-lambda (unsigned-int32) nonnull-char-string "kont_provider_loaded_plugin_name_shim"))
  (define c-kont-linear-cuda-cublaslt-register-dynamic (c-lambda (nonnull-char-string) int32 "kont_linear_cuda_cublaslt_register_dynamic"))
  (define c-kont-provider-plugin-self-test (c-lambda (nonnull-char-string) int32 "kont_provider_plugin_self_test")))
