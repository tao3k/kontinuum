;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Copy mmap Weights, Decoupled SSM Config, Idle GPU Memory Reclaim,
;;; Plan Bytecode, Weight Binding & Layer-4 Provider Plugin ABI FFI
;;; (`csrc/ffi-looped.ss`, ADR-0189).
;;;
;;; All looped self-speculation, dynamic depth, mixed-depth batch, row confidence/topk,
;;; MTP proposal, and spec-policy orchestration excised into pure Gerbil/Gambit Scheme
;;; (`runtime/emmu-kv/spec-orchestrator.ss`).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-looped#"
  (headers "kont_abi.h" "kont_linear_backend.h" "kont_plan_bytecode.h" "kont_provider_plugin.h" "kont_profile_dispatch.h" "kont_weight_binding.h" "<stdint.h>")
  (ptr-types kont_model_t kont_batch_ctx_t kont_engine_t)
  (decls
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
    }")
  (fns
    ;; Zero-Copy mmap Metal Weights, Decoupled SSM Pool Config & Idle GPU Reclaim
    (c-kont-model-set-weight-mem-mode   (kont_model_t* unsigned-int32) int32 "kont_model_set_weight_mem_mode")
    (c-kont-model-weight-mem-mode       (kont_model_t*) unsigned-int32 "kont_model_weight_mem_mode")
    (c-kont-model-mmap-bytes            (kont_model_t*) unsigned-int64 "kont_model_mmap_bytes")
    (c-kont-model-set-ssm-pool-config   (kont_model_t* unsigned-int32 unsigned-int32) int32 "kont_model_set_ssm_pool_config")
    (c-kont-model-ssm-pool-slot-bytes   (kont_model_t*) unsigned-int32 "kont_model_ssm_pool_slot_bytes")
    (c-kont-model-ssm-state-mode        (kont_model_t*) unsigned-int32 "kont_model_ssm_state_mode")
    (c-kont-model-ssm-decoupled         (kont_model_t*) unsigned-int32 "kont_model_ssm_decoupled")
    (c-kont-engine-reclaim-idle-gpu-mem (kont_engine_t*) void "kont_engine_reclaim_idle_gpu_mem")
    (c-kont-model-loop-core-start       (kont_model_t*) unsigned-int32 "kont_model_loop_core_start")
    (c-kont-model-loop-core-end         (kont_model_t*) unsigned-int32 "kont_model_loop_core_end")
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
    ;; Unbounded Scheme Plan Bytecode & Layer-4 External Attention Provider ABI
    (c-kont-engine-install-plan-bytecode-u32 (kont_engine_t* int32 int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_engine_install_plan_bytecode_u32_shim")
    (c-kont-engine-active-plan-digest        (kont_engine_t*) unsigned-int64 "kont_engine_active_plan_digest")
    (c-kont-engine-active-plan-op-count      (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_op_count")
    (c-kont-engine-active-plan-scheme-owned  (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_scheme_owned")
    (c-kont-engine-active-plan-ext-provider-ops (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_ext_provider_ops")
    (c-kont-engine-active-plan-unrolled-layers  (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_unrolled_layers")
    (c-kont-engine-active-plan-fused-saved-ops  (kont_engine_t*) unsigned-int32 "kont_engine_active_plan_fused_saved_ops")
    (c-kont-attn-active-provider-name        (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) nonnull-char-string "___return((char *)kont_attn_active_provider_name(___arg1, ___arg2, ___arg3, ___arg4));")
    ;; Profile-Driven Model-Blind Kernel Dispatch Policy Table & SSM Ring Budget Guard
    (c-kont-kernel-dispatch-install-u32      (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_kernel_dispatch_install_u32_shim")
    (c-kont-kernel-dispatch-active-select    (unsigned-int16 unsigned-int16 unsigned-int8 unsigned-int32 unsigned-int32 unsigned-int8 unsigned-int32) unsigned-int32 "kont_kernel_dispatch_active_select")
    (c-kont-kernel-dispatch-active-digest    () unsigned-int64 "kont_kernel_dispatch_active_digest")
    (c-kont-kernel-dispatch-active-generation () unsigned-int32 "kont_kernel_dispatch_active_generation")
    (c-kont-kernel-dispatch-active-rule-count () unsigned-int32 "kont_kernel_dispatch_active_rule_count")
    (c-kont-kernel-dispatch-reset            () void "kont_kernel_dispatch_reset")
    ;; Profile-Driven Model-Blind Weight Binding Table
    (c-kont-weight-binding-install-u8        (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64) int32 "kont_weight_binding_install_u8_shim")
    (c-kont-weight-binding-active-digest     () unsigned-int64 "kont_weight_binding_active_digest")
    (c-kont-weight-binding-active-generation () unsigned-int32 "kont_weight_binding_active_generation")
    (c-kont-weight-binding-active-entry-count () unsigned-int32 "kont_weight_binding_active_entry_count")
    (c-kont-weight-binding-active-meta-flags () unsigned-int32 "kont_weight_binding_active_meta_flags")
    (c-kont-weight-binding-reset             () void "kont_weight_binding_reset")
    ;; Pure Declarative Layer-Slice Plan & OS Prefetch/Evict ABI
    (c-kont-batch-set-layer-slice-plan       (kont_batch_ctx_t* unsigned-int32 unsigned-int32 unsigned-int32) void "kont_batch_set_layer_slice_plan")
    (c-kont-engine-prefetch-layer-range      (kont_engine_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_engine_prefetch_layer_range")
    (c-kont-engine-evict-layer-range         (kont_engine_t* unsigned-int32 unsigned-int32) unsigned-int64 "kont_engine_evict_layer_range")
    (c-kont-model-cold-tail-bytes            (kont_model_t* unsigned-int32) unsigned-int64 "kont_model_cold_tail_bytes")
    (c-kont-model-min-cold-tail-layers       (kont_model_t* unsigned-int64 unsigned-int32) unsigned-int32 "kont_model_min_cold_tail_layers")))
