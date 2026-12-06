;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Platform Hardware Taxonomy, Portable CPU SIMD Introspection, and
;;; Isolated Live-Evolution Metal PSO Qualification FFI bindings (ADR-0009).
;;; Re-exported transparently by `:tao3k/kontinuum/csrc/ffi`.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-platform#"
  (headers "kont_abi.h" "kont_substrate_framework.h")
  (decls
    "static int32_t kont_substrate_fw_caps_u64_shim(___SCMOBJ out_u64) {
       if (out_u64 == ___FAL) return 0;
       if ((uint32_t)___INT(___U64VECTORLENGTH(out_u64)) < 6u) return 0;
       uint64_t *dst = ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR));
       return kont_substrate_framework_pack_caps_u64(dst);
     }")
  (fns
    ;; OS & Hardware Backend Taxonomy (ADR-0009)
    (c-kont-host-os-name              ()                     nonnull-char-string "___return((char *)kont_host_os_name());")
    (c-kont-host-arch-name            ()                     nonnull-char-string "___return((char *)kont_host_arch_name());")
    (c-kont-backend-count             ()                     unsigned-int32      "kont_backend_count")
    (c-kont-backend-vendor            (nonnull-char-string)  nonnull-char-string "___return((char *)kont_backend_vendor(___arg1));")
    (c-kont-backend-runtime-api       (nonnull-char-string)  nonnull-char-string "___return((char *)kont_backend_runtime_api(___arg1));")
    (c-kont-backend-device-class      (nonnull-char-string)  int32               "kont_backend_device_class")
    (c-kont-backend-os-mask           (nonnull-char-string)  unsigned-int32      "kont_backend_os_mask")
    ;; Portable CPU SIMD Q4_0 & Pthread Pool Introspection / Verifier
    (c-kont-cpu-simd-isa-name         ()                     nonnull-char-string "___return((char *)kont_cpu_simd_isa_name());")
    (c-kont-cpu-pool-thread-count     ()                     unsigned-int32      "kont_cpu_pool_thread_count")
    (c-kont-verify-cpu-simd-q4-parity (unsigned-int32 unsigned-int32) int32      "kont_verify_cpu_simd_q4_parity")
    ;; C Substrate Mechanism Framework Read-Only Capability Manifest (ADR-0089)
    (c-kont-substrate-framework-caps-u64 (scheme-object)     int32               "kont_substrate_fw_caps_u64_shim")
    ;; Isolated Live-Evolution Metal PSO Qualification & Pure-AST JIT Compiler Check
    (c-kont-metal-eval-reset-worker      ()                  void                "kont_metal_eval_reset_worker")
    (c-kont-metal-eval-is-healthy        ()                  int32               "kont_metal_eval_is_healthy")
    (c-kont-metal-eval-last-compile-us   ()                  unsigned-int64      "kont_metal_eval_last_compile_us")
    (c-kont-metal-eval-last-baseline-us  ()                  unsigned-int64      "kont_metal_eval_last_baseline_us")
    (c-kont-metal-eval-last-candidate-us ()                  unsigned-int64      "kont_metal_eval_last_candidate_us")
    (c-kont-metal-verify-msl-compiles
      (nonnull-char-string nonnull-char-string) int32 "kont_metal_verify_msl_compiles")
    (c-kont-metal-eval-rmsnorm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_rmsnorm_candidate_0ulp")
    (c-kont-metal-eval-residual-rmsnorm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_residual_rmsnorm_candidate_0ulp")
    (c-kont-metal-eval-head-rmsnorm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_head_rmsnorm_candidate_0ulp")
    (c-kont-metal-eval-rmsnorm-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_rmsnorm_fwht_candidate_0ulp")
    (c-kont-metal-eval-residual-rmsnorm-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_residual_rmsnorm_fwht_candidate_0ulp")
    (c-kont-metal-eval-gdn-v-perm-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_gdn_v_perm_fwht_candidate_0ulp")
    (c-kont-metal-eval-sigmoid-gate-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_sigmoid_gate_fwht_candidate_0ulp")
    (c-kont-metal-eval-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_fwht_candidate_0ulp")
    (c-kont-metal-eval-q4-gemm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_q4_gemm_candidate_0ulp")
    (c-kont-metal-eval-flash-gqa-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_flash_gqa_candidate_0ulp")
    (c-kont-metal-eval-q2t-gemm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_q2t_gemm_candidate_0ulp")
    (c-kont-metal-eval-q2t-swiglu-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_q2t_swiglu_candidate_0ulp")
    (c-kont-metal-eval-ptq1-gemm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_ptq1_gemm_candidate_0ulp")
    (c-kont-metal-eval-ptq1-swiglu-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_ptq1_swiglu_candidate_0ulp")
    (c-kont-metal-eval-ptq1-multi-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_ptq1_multi_candidate_0ulp")
    (c-kont-metal-eval-candidate-0ulp
      (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_candidate_0ulp")
    (c-kont-metal-promote-certified-pso
      (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_promote_certified_pso")
    (c-kont-metal-pso-generation         ()                  unsigned-int64      "kont_metal_pso_generation")
    (c-kont-metal-rollback-psos          ()                  void                "kont_metal_rollback_psos")
    (c-kont-metal-generated-shader-digest (nonnull-char-string) unsigned-int64   "kont_metal_generated_shader_digest")))
