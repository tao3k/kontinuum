;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Platform Hardware Taxonomy, Portable CPU SIMD Introspection, and
;;; Isolated Live-Evolution Metal PSO Qualification FFI bindings (ADR-0009).
;;; Re-exported transparently by `:tao3k/kontinuum/csrc/ffi`.
;;;
;;; Pure compile-time Gerbil `defsyntax` expansion into native Gambit `c-lambda`
;;; (zero duplicate export/extern/namespace tables, zero manual C shim stubs).

(defsyntax (define-platform-c-lambdas stx)
  (syntax-case stx ()
    ((ctx (sym args ret cexpr) ...)
     (let* ((specs (syntax->datum #'((sym args ret cexpr) ...)))
            (syms  (map car specs))
            (defs  (map (lambda (sp)
                          (let ((s (list-ref sp 0))
                                (a (list-ref sp 1))
                                (r (list-ref sp 2))
                                (c (list-ref sp 3)))
                            `(define ,s (c-lambda ,a ,r ,c))))
                        specs)))
       (datum->syntax
        #'ctx
        `(begin
           (export ,@syms)
           (extern ,@syms)
           (begin-foreign
             (c-declare "#include \"kont_abi.h\"")
             (namespace ("tao3k/kontinuum/csrc/ffi-platform#" ,@syms))
             ,@defs)))))))

(define-platform-c-lambdas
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
  ;; Isolated Live-Evolution Metal PSO Qualification
  (c-kont-metal-eval-reset-worker   ()                     void                "kont_metal_eval_reset_worker")
  (c-kont-metal-eval-is-healthy     ()                     int32               "kont_metal_eval_is_healthy")
  (c-kont-metal-eval-last-compile-us   ()                  unsigned-int64      "kont_metal_eval_last_compile_us")
  (c-kont-metal-eval-last-baseline-us  ()                  unsigned-int64      "kont_metal_eval_last_baseline_us")
  (c-kont-metal-eval-last-candidate-us ()                  unsigned-int64      "kont_metal_eval_last_candidate_us")
  (c-kont-metal-eval-rmsnorm-candidate-0ulp
    (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_rmsnorm_candidate_0ulp")
  (c-kont-metal-eval-residual-rmsnorm-candidate-0ulp
    (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_residual_rmsnorm_candidate_0ulp")
  (c-kont-metal-eval-rmsnorm-fwht-candidate-0ulp
    (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_rmsnorm_fwht_candidate_0ulp")
  (c-kont-metal-eval-residual-rmsnorm-fwht-candidate-0ulp
    (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_residual_rmsnorm_fwht_candidate_0ulp")
  (c-kont-metal-eval-q4-gemm-candidate-0ulp
    (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_q4_gemm_candidate_0ulp")
  (c-kont-metal-eval-flash-gqa-candidate-0ulp
    (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_flash_gqa_candidate_0ulp")
  (c-kont-metal-promote-certified-pso
    (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_promote_certified_pso")
  (c-kont-metal-pso-generation      ()                     unsigned-int64      "kont_metal_pso_generation")
  (c-kont-metal-rollback-psos       ()                     void                "kont_metal_rollback_psos"))
