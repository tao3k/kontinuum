;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme True-SMP Multi-Backend Verification Suite for ADR-0018
;;; Orthogonal Frontier Primitives: MLA, DSA Sparse-MLA, GQA+QK-Norm, and
;;; 0-ULP Sparse MoE (Softmax & Sigmoid+Aux-Free Bias, unbounded E > 256)
;;; across Portable C11 CPU SIMD and Apple Silicon Metal GPU.

(import :tao3k/kontinuum/runtime/emmu-kv/platform-catalog
        :std/test
        :tao3k/kontinuum/csrc/ffi)

(export mla-moe-test)

(def mla-moe-test
  (test-suite "ADR-0018 Orthogonal MLA / DSA Sparse-MLA & 0-ULP Sparse MoE (CPU + Metal)"
    (test-case "MLA latent slot compression and 17/32 orthogonal Q8_0 composition"
      (let ((slot-f16 (mla-slot-bytes 576 1))
            (slot-q8  (mla-slot-bytes 576 6))
            (slot-f32 (mla-slot-bytes 576 0)))
        (check slot-f16 => 1152)
        (check slot-q8  => 612)
        (check slot-f32 => 2304)
        (check (* slot-q8 32) => (* slot-f16 17))
        ;; Fail-closed when 32 !| latent_dim for Q8_0
        (check (mla-slot-bytes 52 6) => 0)))

    (test-case "Orthogonal MLA+MoE and GQA+QK-Norm+MoE metadata, DSA config, and fail-closed checks"
      (let ((m1 (c-kont-model-create-mla-moe 2 128 4 48 32 16 8 2 96 64 128 8 4242))
            (m2 (c-kont-model-create-gqa-moe 2 128 4 2 1 8 2 96 64 128 8 4243)))
        (try
          (check (not (not m1)) => #t)
          (check (c-kont-model-state-kind m1) => 1)
          (check (c-kont-model-arch-name m1) => "mla-moe")
          (check (c-kont-model-mla-latent-dim m1) => 64)
          (check (c-kont-model-n-routed-experts m1) => 8)
          (check (c-kont-model-n-experts-per-tok m1) => 2)
          ;; DSA Top-K blocks: reject 1 fail-closed; accept 3
          (check (c-kont-model-set-mla-sparse-topk-blocks m1 1) => -1)
          (check (c-kont-model-set-mla-sparse-topk-blocks m1 3) => 0)
          (check (c-kont-model-mla-sparse-topk-blocks m1) => 3)
          ;; MoE routing kind: accept Sigmoid+Bias (1), reject invalid (99)
          (check (c-kont-model-set-moe-routing-kind m1 1) => 0)
          (check (c-kont-model-moe-routing-kind m1) => 1)
          (check (c-kont-model-set-moe-routing-kind m1 99) => -1)

          ;; Orthogonal GQA + QK-Norm + Sparse MoE (`KONT_STATE_PAGED_KV = 0`)
          (check (not (not m2)) => #t)
          (check (c-kont-model-state-kind m2) => 0)
          (check (c-kont-model-arch-name m2) => "gqa-moe")
          (check (c-kont-model-has-qk-norm m2) => 1)
          (check (c-kont-model-n-routed-experts m2) => 8)
          (finally
            (when m1 (c-kont-model-destroy m1))
            (when m2 (c-kont-model-destroy m2))))))

    (test-case "Full 0-ULP oracle matrix passes on CPU and Apple Metal (MLA, DSA, Sigmoid+Bias, GQA+MoE, E=264)"
      (check (c-kont-verify-mla-moe-0ulp "cpu") => 1)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-mla-moe-0ulp "metal") => 1)))

    (test-case "ADR-0020 Zero-copy quantized GGUF roundtrip (F32/F16/BF16/FP8/Q8_0/Q4_0) & CPU==Metal parity"
      (check (c-kont-verify-mla-moe-gguf-0ulp "cpu") => 1)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-mla-moe-gguf-0ulp "metal") => 1)))))
