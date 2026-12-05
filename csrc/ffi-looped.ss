;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave B1/B2 Zero-Copy mmap Weights, Decoupled O(1) COW Hybrid-SSM Pool,
;;; Idle GPU Memory Reclaim, Looped Self-Speculation, Dynamic Recurrent Depth,
;;; Plan Bytecode & Layer-4 Provider Plugin ABI FFI bindings.
;;; Re-exported transparently by `:tao3k/kontinuum/csrc/ffi`.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-looped#"
  (headers "kont_abi.h" "kont_abi_spec_frontier.h" "kont_linear_backend.h" "kont_plan_bytecode.h" "kont_provider_plugin.h" "kont_profile_dispatch.h" "kont_profile_bundle.h" "kont_spec_policy.h" "kont_weight_binding.h" "<stdint.h>")
  (ptr-types kont_seq_t kont_model_t kont_batch_ctx_t kont_engine_t)
  (decls
    "static int32_t kont_engine_row_confidence_f32_shim(const kont_engine_t *eng, uint32_t row, ___SCMOBJ out_f32) {
      int32_t top1 = -1; float p1 = 0.0f, mg = 0.0f, ent = 0.0f;
      int32_t ok = kont_engine_row_confidence_f32(eng, row, &top1, &p1, &mg, &ent);
      float *o = ___CAST(float *, ___BODY_AS(out_f32, ___tF32VECTOR));
      o[0] = (float)top1; o[1] = p1; o[2] = mg; o[3] = ent;
      return ok;
    }"
    "static int32_t kont_engine_looped_self_spec_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos, int32_t cur_tok, uint32_t dp, uint32_t dw, float min_mg, ___SCMOBJ pf_s32, uint32_t pf_len, int32_t det, ___SCMOBJ acc_s32, ___SCMOBJ dr_u32) {
      const int32_t *pf = (pf_len > 0u && pf_s32 != ___FAL) ? ___CAST(const int32_t *, ___BODY_AS(pf_s32, ___tS32VECTOR)) : NULL;
      uint32_t drafted = 0u;
      int32_t n = kont_engine_looped_self_spec_step(eng, bc, seq, pos, cur_tok, dp, dw, min_mg, pf, pf_len, NULL, det, ___CAST(int32_t *, ___BODY_AS(acc_s32, ___tS32VECTOR)), &drafted);
      ___CAST(uint32_t *, ___BODY_AS(dr_u32, ___tU32VECTOR))[0] = drafted;
      return n;
    }"
    "static int32_t kont_engine_looped_self_spec_batch_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, ___SCMOBJ mw_s32, uint32_t dp, int32_t eos, int32_t det, uint32_t stride, ___SCMOBJ out_s32, ___SCMOBJ cnt_u32, ___SCMOBJ dr_u32) {
      return kont_engine_looped_self_spec_batch_from_bc(eng, bc, ___CAST(const int32_t *, ___BODY_AS(mw_s32, ___tS32VECTOR)), dp, eos, det, stride, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)), ___CAST(uint32_t *, ___BODY_AS(cnt_u32, ___tU32VECTOR)), ___CAST(uint32_t *, ___BODY_AS(dr_u32, ___tU32VECTOR)));
    }"
    "static int32_t kont_engine_dynamic_depth_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos, int32_t cur_tok, uint32_t tp, uint32_t win, float mg_th, float pr_th, int32_t det, ___SCMOBJ out_s32, ___SCMOBJ meta_u32, ___SCMOBJ mg_f32) {
      uint32_t used = 1u, esc = 0u; float min_m = 0.0f;
      int32_t n = kont_engine_dynamic_depth_step(eng, bc, seq, pos, cur_tok, tp, win, mg_th, pr_th, NULL, det, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)), &used, &esc, &min_m);
      uint32_t *mu = ___CAST(uint32_t *, ___BODY_AS(meta_u32, ___tU32VECTOR));
      mu[0] = used; mu[1] = esc;
      ___CAST(float *, ___BODY_AS(mg_f32, ___tF32VECTOR))[0] = min_m;
      return n;
    }"
    "static int32_t kont_engine_row_topk_s32_shim(const kont_engine_t *eng, uint32_t row, uint32_t k, ___SCMOBJ ids_s32, ___SCMOBJ probs_f32) {
      int32_t *ip = ___CAST(int32_t *, ___BODY_AS(ids_s32, ___tS32VECTOR));
      float *pp = (probs_f32 == ___FAL) ? NULL : ___CAST(float *, ___BODY_AS(probs_f32, ___tF32VECTOR));
      return kont_engine_row_topk_tokens(eng, row, k, ip, pp);
    }"
    "static int32_t kont_model_mtp_propose_s32_shim(const kont_model_t *m, ___SCMOBJ last_hid_f32, int32_t root_tok, uint32_t max_steps, int32_t eos_id, ___SCMOBJ out_s32) {
      if (!m || out_s32 == ___FAL) return 0;
      uint32_t cap = (uint32_t)___INT(___S32VECTORLENGTH(out_s32));
      uint32_t steps = (max_steps < cap) ? max_steps : cap;
      const float *hid = (last_hid_f32 == ___FAL) ? NULL : ___CAST(const float *, ___BODY_AS(last_hid_f32, ___tF32VECTOR));
      return kont_model_mtp_propose_tokens(m, hid, root_tok, steps, eos_id, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)));
    }"
    "static int32_t kont_engine_mixed_depth_batch_s32_shim(kont_engine_t *eng, kont_batch_ctx_t *bc, ___SCMOBJ pins_u32, uint32_t def_tp, float mg_th, float pr_th, int32_t det, ___SCMOBJ out_s32, ___SCMOBJ used_u32, ___SCMOBJ mg_f32) {
      const uint32_t *pins = (pins_u32 == ___FAL) ? NULL : ___CAST(const uint32_t *, ___BODY_AS(pins_u32, ___tU32VECTOR));
      uint32_t *used = (used_u32 == ___FAL) ? NULL : ___CAST(uint32_t *, ___BODY_AS(used_u32, ___tU32VECTOR));
      float *mg = (mg_f32 == ___FAL) ? NULL : ___CAST(float *, ___BODY_AS(mg_f32, ___tF32VECTOR));
      return kont_engine_mixed_depth_batch_from_bc(eng, bc, pins, def_tp, mg_th, pr_th, det, ___CAST(int32_t *, ___BODY_AS(out_s32, ___tS32VECTOR)), used, mg);
    }"
    "static int32_t kont_engine_install_plan_bytecode_u32_shim(kont_engine_t *eng, int32_t regime, int32_t req0, ___SCMOBJ words_u32, uint32_t op_count, uint32_t n_layers, uint32_t gen, uint32_t saved_ops, uint64_t expected_digest) {
      const uint32_t *w = ___CAST(const uint32_t *, ___BODY_AS(words_u32, ___tU32VECTOR));
      return kont_engine_install_plan_bytecode(eng, regime, req0, w, op_count, n_layers, gen, saved_ops, expected_digest);
    }"
    "static int32_t kont_kernel_dispatch_install_u32_shim(___SCMOBJ words_u32, uint32_t rule_count, uint32_t max_sram, uint32_t req0, uint32_t gen, uint64_t expected_digest) {
      const uint32_t *w = ___CAST(const uint32_t *, ___BODY_AS(words_u32, ___tU32VECTOR));
      return kont_kernel_dispatch_install_u32(w, rule_count, max_sram, (uint8_t)(req0 ? 1u : 0u), gen, expected_digest);
    }"
    "static int32_t kont_weight_binding_install_u8_shim(___SCMOBJ buf_u8, uint32_t buf_len, uint32_t entry_count, uint32_t meta_flags, uint32_t gen, uint64_t expected_digest) {
      const uint8_t *b = ___CAST(const uint8_t *, ___BODY_AS(buf_u8, ___tU8VECTOR));
      return kont_weight_binding_install_u8(b, (size_t)buf_len, entry_count, meta_flags, gen, expected_digest);
    }"
    "static int32_t kont_profile_bundle_install_atomic_u32_shim(___SCMOBJ kdt_u32, uint32_t kdt_n, uint32_t max_sram, ___SCMOBJ pol_u32, uint32_t pol_n, uint32_t req0, uint32_t gen, uint64_t wbt_d, uint64_t plan_d, uint64_t kdt_d, uint64_t pol_d, uint64_t bun_d) {
      const uint32_t *kw = ___CAST(const uint32_t *, ___BODY_AS(kdt_u32, ___tU32VECTOR));
      const uint32_t *pw = ___CAST(const uint32_t *, ___BODY_AS(pol_u32, ___tU32VECTOR));
      return kont_profile_bundle_install_atomic_u32(kw, kdt_n, max_sram, pw, pol_n, (uint8_t)(req0 ? 1u : 0u), gen, wbt_d, plan_d, kdt_d, pol_d, bun_d);
    }"
    "static int32_t kont_spec_policy_install_u32_shim(___SCMOBJ words_u32, uint32_t word_count, uint64_t expected_digest) {
      const uint32_t *w = ___CAST(const uint32_t *, ___BODY_AS(words_u32, ___tU32VECTOR));
      return kont_spec_policy_install_u32(w, word_count, expected_digest);
    }")
  (fns
    ;; Wave B1: Zero-Copy mmap Metal Weights, Decoupled SSM Pool & Idle GPU Reclaim
    (c-kont-model-set-weight-mem-mode   (kont_model_t* unsigned-int32) int32 "kont_model_set_weight_mem_mode")
    (c-kont-model-weight-mem-mode       (kont_model_t*) unsigned-int32 "kont_model_weight_mem_mode")
    (c-kont-model-mmap-bytes            (kont_model_t*) unsigned-int64 "kont_model_mmap_bytes")
    (c-kont-model-set-ssm-pool-config   (kont_model_t* unsigned-int32 unsigned-int32) int32 "kont_model_set_ssm_pool_config")
    (c-kont-model-ssm-pool-slot-bytes   (kont_model_t*) unsigned-int32 "kont_model_ssm_pool_slot_bytes")
    (c-kont-model-ssm-state-mode        (kont_model_t*) unsigned-int32 "kont_model_ssm_state_mode")
    (c-kont-model-ssm-decoupled         (kont_model_t*) unsigned-int32 "kont_model_ssm_decoupled")
    (c-kont-engine-reclaim-idle-gpu-mem (kont_engine_t*) void "kont_engine_reclaim_idle_gpu_mem")
    ;; Wave B2/B3: Looped Self-Speculation, Dynamic Recurrent Depth & Q2T mmap Sidecar
    (c-kont-model-has-mtp-head          (kont_model_t*) unsigned-int32 "kont_model_has_mtp_head")
    (c-kont-model-attach-synthetic-mtp-head (kont_model_t* unsigned-int64) int32 "kont_model_attach_synthetic_mtp_head")
    (c-kont-model-mtp-propose-s32       (kont_model_t* scheme-object int32 unsigned-int32 int32 scheme-object) int32 "kont_model_mtp_propose_s32_shim")
    (c-kont-model-loop-core-start       (kont_model_t*) unsigned-int32 "kont_model_loop_core_start")
    (c-kont-model-loop-core-end         (kont_model_t*) unsigned-int32 "kont_model_loop_core_end")
    (c-kont-engine-row-confidence-f32   (kont_engine_t* unsigned-int32 scheme-object) int32 "kont_engine_row_confidence_f32_shim")
    (c-kont-engine-looped-self-spec-s32 (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 unsigned-int32 unsigned-int32 float32 scheme-object unsigned-int32 int32 scheme-object scheme-object) int32 "kont_engine_looped_self_spec_s32_shim")
    (c-kont-engine-looped-self-spec-batch-s32 (kont_engine_t* kont_batch_ctx_t* scheme-object unsigned-int32 int32 int32 unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_engine_looped_self_spec_batch_s32_shim")
    (c-kont-verify-looped-self-spec-batch-0ulp (nonnull-char-string) int32 "kont_verify_looped_self_spec_batch_0ulp")
    (c-kont-engine-dynamic-depth-s32    (kont_engine_t* kont_batch_ctx_t* kont_seq_t* unsigned-int32 int32 unsigned-int32 unsigned-int32 float32 float32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_dynamic_depth_s32_shim")
    (c-kont-engine-row-topk-s32         (kont_engine_t* unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_engine_row_topk_s32_shim")
    (c-kont-engine-mixed-depth-batch-s32 (kont_engine_t* kont_batch_ctx_t* scheme-object unsigned-int32 float32 float32 int32 scheme-object scheme-object scheme-object) int32 "kont_engine_mixed_depth_batch_s32_shim")
    (c-kont-engine-q2t-mmap-bytes       (kont_engine_t*) unsigned-int64 "kont_engine_q2t_mmap_bytes")
    (c-kont-engine-mmap-resident-kb     (kont_engine_t*) unsigned-int64 "kont_engine_mmap_resident_kb")
    (c-kont-engine-mmap-extent-kb       (kont_engine_t*) unsigned-int64 "kont_engine_mmap_extent_kb")
    (c-kont-engine-mmap-resident-bounded-kb
      (kont_engine_t* unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64)
      unsigned-int64 "kont_engine_mmap_resident_bounded_kb")
    (c-kont-mincore-last-chunks-probed  () unsigned-int32 "kont_mincore_last_chunks_probed")
    (c-kont-mincore-last-chunks-total   () unsigned-int32 "kont_mincore_last_chunks_total")
    (c-kont-engine-advise-cold-weights  (kont_engine_t* int32) unsigned-int64 "kont_engine_advise_cold_weights")
    (c-kont-engine-looped-zero-copy-bytes (kont_engine_t*) unsigned-int64 "kont_engine_looped_zero_copy_bytes")
    (c-kont-batch-looped-prelude-skips  (kont_batch_ctx_t*) unsigned-int64 "kont_batch_looped_prelude_skips")
    ;; Leverage 2: Unbounded Scheme Plan Bytecode & Layer-4 External Attention Provider ABI
    (c-kont-engine-install-plan-bytecode-u32 (kont_engine_t* int32 int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_engine_install_plan_bytecode_u32_shim")
    (c-kont-engine-active-plan-digest        (kont_engine_t*) unsigned-int64 "kont_engine_active_plan_digest")
    (c-kont-engine-active-plan-op-count      (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_op_count")
    (c-kont-engine-active-plan-scheme-owned  (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_scheme_owned")
    (c-kont-engine-active-plan-ext-provider-ops (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_ext_provider_ops")
    (c-kont-engine-active-plan-unrolled-layers  (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_unrolled_layers")
    (c-kont-engine-active-plan-fused-saved-ops  (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_fused_saved_ops")
    (c-kont-plan-bytecode-self-test          () int32 "kont_plan_bytecode_self_test")
    (c-kont-attn-active-provider-name        (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) nonnull-char-string "___return((char *)kont_attn_active_provider_name(___arg1, ___arg2, ___arg3, ___arg4));")
    (c-kont-attn-provider-self-test          () int32 "kont_attn_provider_self_test")
    ;; Stage III: Layer-4 Dynamic Shared-Library Provider Plugin ABI
    (c-kont-provider-load-plugin-so          (nonnull-char-string) int32 "kont_provider_load_plugin_so")
    (c-kont-provider-load-plugin-list        (nonnull-char-string int32) int32 "kont_provider_load_plugin_list")
    (c-kont-provider-unload-all-plugins      () int32 "kont_provider_unload_all_plugins")
    (c-kont-provider-loaded-plugin-count     () unsigned-int32 "kont_provider_loaded_plugin_count")
    (c-kont-provider-loaded-plugin-name      (unsigned-int32) nonnull-char-string "___return((char *)kont_provider_loaded_plugin_name(___arg1));")
    (c-kont-linear-cuda-cublaslt-register-dynamic (nonnull-char-string) int32 "kont_linear_cuda_cublaslt_register_dynamic")
    (c-kont-provider-plugin-self-test        (nonnull-char-string) int32 "kont_provider_plugin_self_test")
    ;; Profile-Driven Model-Blind Kernel Dispatch Policy Table & SSM Ring Budget Guard
    (c-kont-kernel-dispatch-install-u32      (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_kernel_dispatch_install_u32_shim")
    (c-kont-kernel-dispatch-active-select    (unsigned-int16 unsigned-int16 unsigned-int8 unsigned-int32 unsigned-int32 unsigned-int8 unsigned-int32) unsigned-int32 "kont_kernel_dispatch_active_select")
    (c-kont-kernel-dispatch-active-digest    () unsigned-int64 "kont_kernel_dispatch_active_digest")
    (c-kont-kernel-dispatch-active-generation () unsigned-int32 "kont_kernel_dispatch_active_generation")
    (c-kont-kernel-dispatch-active-rule-count () unsigned-int32 "kont_kernel_dispatch_active_rule_count")
    (c-kont-kernel-dispatch-reset            () void "kont_kernel_dispatch_reset")
    (c-kont-ssm-ring-max-rows-checked        (unsigned-int32 unsigned-int32) unsigned-int32 "kont_ssm_ring_max_rows_checked")
    ;; Unified Atomic Profile Bundle (WBT + Plan + KDT + RuntimePolicy + O(1) Rollback)
    (c-kont-profile-bundle-install-atomic-u32 (scheme-object unsigned-int32 unsigned-int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_profile_bundle_install_atomic_u32_shim")
    (c-kont-profile-bundle-rollback          () int32 "kont_profile_bundle_rollback")
    (c-kont-profile-bundle-acquire-ticket    () int32 "kont_profile_bundle_acquire_ticket")
    (c-kont-profile-bundle-release-ticket    (int32) void "kont_profile_bundle_release_ticket")
    (c-kont-profile-bundle-active-digest     () unsigned-int64 "kont_profile_bundle_active_digest")
    (c-kont-profile-bundle-active-policy-digest () unsigned-int64 "kont_profile_bundle_active_policy_digest")
    (c-kont-profile-bundle-active-generation () unsigned-int32 "kont_profile_bundle_active_generation")
    (c-kont-profile-bundle-rollback-count    () unsigned-int32 "kont_profile_bundle_rollback_count")
    (c-kont-profile-bundle-reset             () void "kont_profile_bundle_reset")
    ;; Compiled Flat Speculation Policy (ADR-0072: POO-lowered C11 execution plane)
    (c-kont-spec-policy-install-u32          (scheme-object unsigned-int32 unsigned-int64) int32 "kont_spec_policy_install_u32_shim")
    (c-kont-spec-policy-active-digest        () unsigned-int64 "kont_spec_policy_active_digest")
    (c-kont-spec-policy-active-generation    () unsigned-int32 "kont_spec_policy_active_generation")
    (c-kont-spec-policy-reset                () void "kont_spec_policy_reset")
    ;; Profile-Driven Model-Blind Weight Binding Table (P2)
    (c-kont-weight-binding-install-u8        (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_weight_binding_install_u8_shim")
    (c-kont-weight-binding-active-digest     () unsigned-int64 "kont_weight_binding_active_digest")
    (c-kont-weight-binding-active-generation () unsigned-int32 "kont_weight_binding_active_generation")
    (c-kont-weight-binding-active-entry-count () unsigned-int32 "kont_weight_binding_active_entry_count")
    (c-kont-weight-binding-active-meta-flags () unsigned-int32 "kont_weight_binding_active_meta_flags")
    (c-kont-weight-binding-reset             () void "kont_weight_binding_reset")
    ;; Stage X-2 (ADR-0059 §6 / ADR-0062): Pure Declarative Layer-Slice Plan & OS Prefetch/Evict ABI
    (c-kont-batch-set-layer-slice-plan       (kont_batch_ctx_t* unsigned-int32 unsigned-int32 unsigned-int32) void "kont_batch_set_layer_slice_plan")
    (c-kont-batch-set-layer-slice            (kont_batch_ctx_t* unsigned-int32 unsigned-int32) void "kont_batch_set_layer_slice")
    (c-kont-engine-prefetch-layer-range      (kont_engine_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_engine_prefetch_layer_range")
    (c-kont-engine-evict-layer-range         (kont_engine_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_engine_evict_layer_range")
    (c-kont-model-cold-tail-bytes            (kont_model_t* unsigned-int32) unsigned-int64 "kont_model_cold_tail_bytes")
    (c-kont-model-min-cold-tail-layers       (kont_model_t* unsigned-int64 unsigned-int32) unsigned-int32 "kont_model_min_cold_tail_layers")
    (c-kont-verify-layer-slice-0ulp          (unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_layer_slice_0ulp")
    (c-kont-verify-layer-slice-backend-0ulp  (nonnull-char-string unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_layer_slice_backend_0ulp")))
