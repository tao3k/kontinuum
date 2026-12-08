;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Only Platform Introspection & Metal PSO Qualification FFI
;;; (`csrc/ffi-platform.ss`, ADR-0191).
;;;
;;; All C SIMD (`kont_simd_*.h`), EMMU (`kont_emmu_*.h`), and framework caps
;;; excised into pure Gerbil/Gambit Scheme (`runtime/emmu-kv/simd-kernels.ss`).
;;; Retains strictly hardware/OS probes and Metal shader/capability actuators (17 FFI).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-platform#"
  (headers "kont_abi.h" "<stdint.h>")
  (decls
    "extern uint64_t kont_substrate_process_rss_bytes(int32_t include_peak);
     static int32_t kont_mtl_cap_buf_xfer_shim(int32_t bid, uint64_t off, ___SCMOBJ vec, uint64_t len, int32_t is_write) {
       if (vec == ___FAL) return -1;
       return kont_mtl_cap_buf_xfer(bid, off, ___CAST(uint8_t*, ___BODY(vec)), len, is_write);
     }
     static uint64_t kont_mtl_cap_cb_dispatch_batch_shim(___SCMOBJ ops_u32, uint32_t n_ops, uint32_t iters) {
       if (ops_u32 == ___FAL) return 0ULL;
       if ((uint32_t)___INT(___U32VECTORLENGTH(ops_u32)) < n_ops * 32u) return 0ULL;
       return kont_mtl_cap_cb_dispatch_batch(___CAST(const uint32_t*, ___BODY_AS(ops_u32, ___tU32VECTOR)), n_ops, iters);
     }")
  (fns
    ;; Zero-fork C11 Kernel Process RSS Probe for FunFlow Watchdog (1)
    (c-kont-substrate-process-rss-bytes  (int32)             unsigned-int64      "kont_substrate_process_rss_bytes")
    ;; Isolated Live-Evolution Metal PSO Qualification & Shader Compiler (11)
    (c-kont-metal-eval-reset-worker      ()                  void                "kont_metal_eval_reset_worker")
    (c-kont-metal-eval-is-healthy        ()                  int32               "kont_metal_eval_is_healthy")
    (c-kont-metal-eval-last-compile-us   ()                  unsigned-int64      "kont_metal_eval_last_compile_us")
    (c-kont-metal-eval-last-baseline-us  ()                  unsigned-int64      "kont_metal_eval_last_baseline_us")
    (c-kont-metal-eval-last-candidate-us ()                  unsigned-int64      "kont_metal_eval_last_candidate_us")
    (c-kont-metal-verify-msl-compiles
      (nonnull-char-string nonnull-char-string) int32 "kont_metal_verify_msl_compiles")
    (c-kont-metal-eval-candidate-0ulp
      (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_candidate_0ulp")
    (c-kont-metal-promote-certified-pso
      (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_promote_certified_pso")
    (c-kont-metal-pso-generation         ()                  unsigned-int64      "kont_metal_pso_generation")
    (c-kont-metal-rollback-psos          ()                  void                "kont_metal_rollback_psos")
    (c-kont-metal-generated-shader-digest (nonnull-char-string) unsigned-int64   "kont_metal_generated_shader_digest")
    ;; Generic Native Metal Capability Primitives (5)
    (c-kont-mtl-cap-compile-pso          (nonnull-char-string nonnull-char-string) int32 "kont_mtl_cap_compile_pso")
    (c-kont-mtl-cap-buf-alloc            (unsigned-int64) int32 "kont_mtl_cap_buf_alloc")
    (c-kont-mtl-cap-buf-xfer             (int32 unsigned-int64 scheme-object unsigned-int64 int32) int32 "kont_mtl_cap_buf_xfer_shim")
    (c-kont-mtl-cap-cb-dispatch-batch    (scheme-object unsigned-int32 unsigned-int32) unsigned-int64 "kont_mtl_cap_cb_dispatch_batch_shim")
    (c-kont-mtl-cap-release              (int32 int32) int32 "kont_mtl_cap_release")))
