;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True-SMP Integration & Bit-Exact Parity Suite (ADR-0086):
;;;   1. Lock-free adaptive-spin CPU pool multi-burst execution across sleep/wake
;;;      transitions (Q4_0 / F16 / Q8_0 SIMD parity + Qwen4 0-ULP primitives)
;;;   2. EMMU-aligned Q8_0 KV quantizer + 4-accumulator NEON GQA attention dot
;;;      multi-step (pos 0..23) B=1 == B=4 0-ULP invariance on Gemma-4 & Qwen4
;;;   3. NeoX RoPE 4-wide NEON rotation bit-exact parity across heads & steps

(import :std/test
        :tao3k/kontinuum/csrc/ffi)

(export lockfree-pool-gqa-kv-and-rope-test)

(def (run-q8-kv-multistep-parity! m steps)
  (let* ((a  (c-kont-arena-create 128 (c-kont-model-kv-block-bytes m)))
         (e  (c-kont-engine-create "cpu" m a 8 64))
         (bc (c-kont-batch-ctx-create m 8 64))
         (s0 (c-kont-seq-create a 64))
         (s1 (c-kont-seq-create a 64))
         (s2 (c-kont-seq-create a 64))
         (s3 (c-kont-seq-create a 64))
         (s4 (c-kont-seq-create a 64)))
    (let loop ((pos 0))
      (when (< pos steps)
        (let ((tok (+ 5 (modulo (* pos 11) 23))))
          (c-kont-batch-reset bc)
          (c-kont-batch-push-unmasked bc s0 pos tok)
          (check (c-kont-engine-batch-exec e bc 1 1) => 1)
          (let ((tok1 (c-kont-batch-result-token bc 0))
                (h1   (c-kont-engine-batch-logits-fnv64 e 0)))
            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked bc s1 pos tok)
            (c-kont-batch-push-unmasked bc s2 pos tok)
            (c-kont-batch-push-unmasked bc s3 pos tok)
            (c-kont-batch-push-unmasked bc s4 pos tok)
            (check (c-kont-engine-batch-exec e bc 1 1) => 4)
            (check (c-kont-batch-result-token bc 0) => tok1)
            (check (c-kont-batch-result-token bc 3) => tok1)
            (check (c-kont-engine-batch-logits-fnv64 e 0) => h1)
            (check (c-kont-engine-batch-logits-fnv64 e 3) => h1)))
        (loop (+ pos 1))))
    (for-each c-kont-seq-release-all (list s0 s1 s2 s3 s4))
    (c-kont-batch-ctx-destroy bc)
    (c-kont-engine-destroy e)
    (check (c-kont-arena-live-blocks a) => 0)
    (c-kont-arena-destroy a)))

(def lockfree-pool-gqa-kv-and-rope-test
  (test-suite "Lock-Free Adaptive-Spin CPU Pool, 4-Acc NEON GQA Q8_0 KV & NeoX RoPE"
    (test-case "Lock-free CPU pool preserves 0-ULP Q4_0/F16/Q8_0 & Qwen4 primitives across bursts"
      (check (c-kont-verify-qwen4-moe-primitives-0ulp) => 1)
      (check (c-kont-verify-batch-invariance-f32 128 4) => 1)
      (check (c-kont-verify-batch-gemm-invariance-f32 128 4) => 1))

    (test-case "Gemma-4 Q8_0 KV quantizer + 4-acc NEON GQA + NeoX RoPE 0-ULP multi-step"
      (let* ((m (c-kont-model-create 2 256 4 2 384 191 8 8601))
             (ok-act (c-kont-model-set-ffn-act-kind m 1))
             (ok-sc  (c-kont-model-set-scalar-controls m 2.0 50.0 30.0))
             (ok-kv  (c-kont-model-set-kv-dtype m 6))) ;; KONT_DTYPE_Q8_0 = 6
        (check ok-act => 0)
        (check ok-sc => 0)
        (check ok-kv => 0)
        (run-q8-kv-multistep-parity! m 20)
        (c-kont-model-destroy m)))

    (test-case "Qwen4-geometry F16 KV + 4-acc NEON GQA + NeoX RoPE 0-ULP multi-step"
      (let* ((m (c-kont-model-create 2 256 4 2 512 257 8 8602))
             (ok-kv (c-kont-model-set-kv-dtype m 1))) ;; KONT_DTYPE_F16 = 1
        (check ok-kv => 0)
        (run-q8-kv-multistep-parity! m 20)
        (c-kont-model-destroy m)))))
