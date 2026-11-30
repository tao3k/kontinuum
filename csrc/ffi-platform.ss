;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Platform Hardware Taxonomy, Portable CPU SIMD Introspection, and
;;; Isolated Live-Evolution Metal PSO Qualification FFI bindings (ADR-0009).
;;; Re-exported transparently by `:tao3k/kontinuum/csrc/ffi`.

(export
  ;; OS & Hardware Backend Taxonomy (ADR-0009)
  c-kont-host-os-name
  c-kont-host-arch-name
  c-kont-backend-count
  c-kont-backend-vendor
  c-kont-backend-runtime-api
  c-kont-backend-device-class
  c-kont-backend-os-mask
  ;; Portable CPU SIMD Q4_0 & Pthread Pool Introspection / Verifier
  c-kont-cpu-simd-isa-name
  c-kont-cpu-pool-thread-count
  c-kont-verify-cpu-simd-q4-parity
  ;; Isolated Live-Evolution Metal PSO Qualification (macOS-only when enabled)
  c-kont-metal-eval-reset-worker
  c-kont-metal-eval-is-healthy
  c-kont-metal-eval-last-compile-us
  c-kont-metal-eval-last-baseline-us
  c-kont-metal-eval-last-candidate-us
  c-kont-metal-eval-rmsnorm-candidate-0ulp
  c-kont-metal-eval-q4-gemm-candidate-0ulp
  c-kont-metal-eval-flash-gqa-candidate-0ulp
  c-kont-metal-promote-certified-pso
  c-kont-metal-pso-generation
  c-kont-metal-rollback-psos
  ;; Phase Q (ADR-0012): COW-Deduplicated Two-Tier HBM<->DRAM & Re-Convergent Restore
  c-kont-arena-set-dram-cow-dedup
  c-kont-arena-dram-dedup-offload-hits
  c-kont-arena-dram-reconverge-restore-hits
  c-kont-offload-seq-restore-new-hbm-blocks
  c-kont-verify-cow-dram-dedup-0ulp
  c-kont-bench-cow-dram-dedup)

(extern
  c-kont-host-os-name
  c-kont-host-arch-name
  c-kont-backend-count
  c-kont-backend-vendor
  c-kont-backend-runtime-api
  c-kont-backend-device-class
  c-kont-backend-os-mask
  c-kont-cpu-simd-isa-name
  c-kont-cpu-pool-thread-count
  c-kont-verify-cpu-simd-q4-parity
  c-kont-metal-eval-reset-worker
  c-kont-metal-eval-is-healthy
  c-kont-metal-eval-last-compile-us
  c-kont-metal-eval-last-baseline-us
  c-kont-metal-eval-last-candidate-us
  c-kont-metal-eval-rmsnorm-candidate-0ulp
  c-kont-metal-eval-q4-gemm-candidate-0ulp
  c-kont-metal-eval-flash-gqa-candidate-0ulp
  c-kont-metal-promote-certified-pso
  c-kont-metal-pso-generation
  c-kont-metal-rollback-psos
  c-kont-arena-set-dram-cow-dedup
  c-kont-arena-dram-dedup-offload-hits
  c-kont-arena-dram-reconverge-restore-hits
  c-kont-offload-seq-restore-new-hbm-blocks
  c-kont-verify-cow-dram-dedup-0ulp
  c-kont-bench-cow-dram-dedup)

(begin-foreign
  (c-declare "#include \"kont_abi.h\"")
  (c-declare "static char *kont_host_os_name_shim(void) { return (char *)kont_host_os_name(); }")
  (c-declare "static char *kont_host_arch_name_shim(void) { return (char *)kont_host_arch_name(); }")
  (c-declare "static char *kont_backend_vendor_shim(const char *nm) { return (char *)kont_backend_vendor(nm); }")
  (c-declare "static char *kont_backend_runtime_api_shim(const char *nm) { return (char *)kont_backend_runtime_api(nm); }")
  (c-declare "static char *kont_cpu_simd_isa_name_shim(void) { return (char *)kont_cpu_simd_isa_name(); }")

  (c-define-type kont_arena_t "kont_arena_t")
  (c-define-type kont_arena_t* (pointer kont_arena_t))
  (c-define-type kont_offload_seq_t "kont_offload_seq_t")
  (c-define-type kont_offload_seq_t* (pointer kont_offload_seq_t))

  (namespace ("tao3k/kontinuum/csrc/ffi-platform#"
              c-kont-host-os-name
              c-kont-host-arch-name
              c-kont-backend-count
              c-kont-backend-vendor
              c-kont-backend-runtime-api
              c-kont-backend-device-class
              c-kont-backend-os-mask
              c-kont-cpu-simd-isa-name
              c-kont-cpu-pool-thread-count
              c-kont-verify-cpu-simd-q4-parity
              c-kont-metal-eval-reset-worker
              c-kont-metal-eval-is-healthy
              c-kont-metal-eval-last-compile-us
              c-kont-metal-eval-last-baseline-us
              c-kont-metal-eval-last-candidate-us
              c-kont-metal-eval-rmsnorm-candidate-0ulp
              c-kont-metal-eval-q4-gemm-candidate-0ulp
              c-kont-metal-eval-flash-gqa-candidate-0ulp
              c-kont-metal-promote-certified-pso
              c-kont-metal-pso-generation
              c-kont-metal-rollback-psos
              c-kont-arena-set-dram-cow-dedup
              c-kont-arena-dram-dedup-offload-hits
              c-kont-arena-dram-reconverge-restore-hits
              c-kont-offload-seq-restore-new-hbm-blocks
              c-kont-verify-cow-dram-dedup-0ulp
              c-kont-bench-cow-dram-dedup))

  (define c-kont-host-os-name (c-lambda () nonnull-char-string "kont_host_os_name_shim"))
  (define c-kont-host-arch-name (c-lambda () nonnull-char-string "kont_host_arch_name_shim"))
  (define c-kont-backend-count (c-lambda () unsigned-int32 "kont_backend_count"))
  (define c-kont-backend-vendor (c-lambda (nonnull-char-string) nonnull-char-string "kont_backend_vendor_shim"))
  (define c-kont-backend-runtime-api (c-lambda (nonnull-char-string) nonnull-char-string "kont_backend_runtime_api_shim"))
  (define c-kont-backend-device-class (c-lambda (nonnull-char-string) int32 "kont_backend_device_class"))
  (define c-kont-backend-os-mask (c-lambda (nonnull-char-string) unsigned-int32 "kont_backend_os_mask"))
  (define c-kont-cpu-simd-isa-name (c-lambda () nonnull-char-string "kont_cpu_simd_isa_name_shim"))
  (define c-kont-cpu-pool-thread-count (c-lambda () unsigned-int32 "kont_cpu_pool_thread_count"))
  (define c-kont-verify-cpu-simd-q4-parity (c-lambda (unsigned-int32 unsigned-int32) int32 "kont_verify_cpu_simd_q4_parity"))
  (define c-kont-metal-eval-reset-worker (c-lambda () void "kont_metal_eval_reset_worker"))
  (define c-kont-metal-eval-is-healthy (c-lambda () int32 "kont_metal_eval_is_healthy"))
  (define c-kont-metal-eval-last-compile-us (c-lambda () unsigned-int64 "kont_metal_eval_last_compile_us"))
  (define c-kont-metal-eval-last-baseline-us (c-lambda () unsigned-int64 "kont_metal_eval_last_baseline_us"))
  (define c-kont-metal-eval-last-candidate-us (c-lambda () unsigned-int64 "kont_metal_eval_last_candidate_us"))
  (define c-kont-metal-eval-rmsnorm-candidate-0ulp (c-lambda (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_rmsnorm_candidate_0ulp"))
  (define c-kont-metal-eval-q4-gemm-candidate-0ulp (c-lambda (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_q4_gemm_candidate_0ulp"))
  (define c-kont-metal-eval-flash-gqa-candidate-0ulp (c-lambda (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_flash_gqa_candidate_0ulp"))
  (define c-kont-metal-promote-certified-pso (c-lambda (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_promote_certified_pso"))
  (define c-kont-metal-pso-generation (c-lambda () unsigned-int64 "kont_metal_pso_generation"))
  (define c-kont-metal-rollback-psos (c-lambda () void "kont_metal_rollback_psos"))
  (define c-kont-arena-set-dram-cow-dedup (c-lambda (kont_arena_t* int32) void "kont_arena_set_dram_cow_dedup"))
  (define c-kont-arena-dram-dedup-offload-hits (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_dram_dedup_offload_hits"))
  (define c-kont-arena-dram-reconverge-restore-hits (c-lambda (kont_arena_t*) unsigned-int64 "kont_arena_dram_reconverge_restore_hits"))
  (define c-kont-offload-seq-restore-new-hbm-blocks (c-lambda (kont_arena_t* kont_offload_seq_t*) unsigned-int32 "kont_offload_seq_restore_new_hbm_blocks"))
  (define c-kont-verify-cow-dram-dedup-0ulp (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_verify_cow_dram_dedup_0ulp"))
  (define c-kont-bench-cow-dram-dedup (c-lambda (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 int32) unsigned-int64 "kont_bench_cow_dram_dedup")))
