;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0073 Phase 3A Integration Test:
;;; Verifies live FFI invocation of `Qwen/Qwen4-35B-A3B` (`qwen4_moe`) portable
;;; C11 primitives: SplitMix64 16-prime PLE n-gram hashing (`seed=1234`, exact
;;; checkpoint multipliers), stratified cold-strata PLE cache (`hot_bytes <= cap`
;;; + prefetch + bit-exact BF16->F32 gather), 4-stream Hyper-Connections with
;;; zero-centered `(1 + w)` Group-RMSNorm, and QSA 4-token compressed-key
;;; block-average Top-K causal indexer.

(import :std/test
        :std/os/pid
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/csrc/ffi-verify)

(export qwen4-moe-primitives-test)

(def qwen4-moe-primitives-test
  (test-suite "ADR-0073 Phase 3A/3B: Qwen4-35B-A3B Portable C11 & Live Metal CST Primitives 0-ULP"
    (test-case "PLE SplitMix64 + Cold-Strata + 4-Stream Hyper-Connections + QSA Indexer 0-ULP (C11)"
      (check (c-kont-verify-qwen4-moe-primitives-0ulp) => 1))
    (test-case "End-to-End Qwen4-MoE Config + 3-GDN/1-QSA Forward + 1L MTP + PLE Prefetch + COW Spec 0-ULP"
      (check (c-kont-verify-qwen4-moe-e2e-0ulp) => 1))
    (test-case "Multi-Shard Safetensors Zero-Copy mmap Qwen4-MoE Loader + Security Fail-Closed 0-ULP"
      (let ((tmp-dir (string-append "/tmp/kont-qwen4-ffi-loader-" (number->string (getpid)))))
        (check (c-kont-verify-qwen4-moe-loader-0ulp tmp-dir) => 1)))
    (test-case "Main Engine kont_model_load (Safetensors + Q4_0/MXFP4 GGUF) + Native 1L MTP + PLE Prefetch 0-ULP"
      (let ((tmp-dir (string-append "/tmp/kont-qwen4-ffi-main-" (number->string (getpid)))))
        (check (c-kont-verify-qwen4-moe-main-engine-0ulp tmp-dir) => 1)))
    (test-case "Main Engine kont_engine_submit CPU (Zero-F32 Quantized GGUF + COW Fork + B=4 0-ULP + DFA + MTP)"
      (let ((tmp-dir (string-append "/tmp/kont-qwen4-ffi-sub-cpu-" (number->string (getpid)))))
        (check (c-kont-verify-qwen4-moe-engine-submit-0ulp tmp-dir "cpu") => 1)))
    (test-case "Live Apple Silicon Metal Single-Source CST 6-Kernel, GPU-Resident Full Multi-Layer & kont_engine_submit 0-ULP"
      (when (> (c-kont-metal-generated-shader-digest "qwen4_moe") 0)
        (check (c-kont-verify-qwen4-moe-metal-0ulp) => 1)
        (check (c-kont-verify-qwen4-moe-metal-fused-step-0ulp) => 1)
        (check (c-kont-verify-qwen4-moe-full-metal-0ulp) => 1)
        (let ((tmp-dir (string-append "/tmp/kont-qwen4-ffi-sub-mtl-" (number->string (getpid)))))
          (check (c-kont-verify-qwen4-moe-engine-submit-0ulp tmp-dir "metal") => 1))))))
