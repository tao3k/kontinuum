;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True-SMP Integration & Bit-Exact Parity Suite (ADR-0085):
;;;   1. Qwen4 HC/PLE/QSA 0-ULP self-verifier with parallel-capable QSA indexer
;;;   2. Gemma-4 multi-step (att_len=1..24 crossing 16-wide NEON softmax & softcap)
;;;      non-power-of-two dim=96 (3x32 vpaddq_f32 chunks) B=1 == B=4 0-ULP parity
;;;   3. Qwen4 SwiGLU power-of-two dim=128 multi-step B=1 == B=4 0-ULP parity
;;;   4. Direct deterministic RMSNorm + GEMM batch invariance across prime/chunk dims

(import :std/test
        :tao3k/kontinuum/csrc/ffi)

(export neon-rmsnorm-softmax-and-par-qsa-test)

(def (run-multistep-parity-check! m steps)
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
        (let ((tok (+ 3 (modulo (* pos 7) 19))))
          ;; B=1 reference
          (c-kont-batch-reset bc)
          (c-kont-batch-push-unmasked bc s0 pos tok)
          (check (c-kont-engine-batch-exec e bc 1 1) => 1)
          (let ((tok1 (c-kont-batch-result-token bc 0))
                (h1   (c-kont-engine-batch-logits-fnv64 e 0)))
            ;; B=4 batch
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

(def neon-rmsnorm-softmax-and-par-qsa-test
  (test-suite "Single-Host NEON Pairwise RMSNorm, Estrin Softmax & Parallel QSA"
    (test-case "Qwen4 HC/PLE/QSA 0-ULP self-verifier passes with parallel QSA path"
      (check (c-kont-verify-qwen4-moe-primitives-0ulp) => 1))

    (test-case "Gemma-4 multi-step (att_len 1..24) softcap + NEON softmax + 3x32 RMSNorm 0-ULP"
      (let* ((m (c-kont-model-create 2 96 4 2 144 131 8 8501))
             (ok-act (c-kont-model-set-ffn-act-kind m 1))
             (ok-sc  (c-kont-model-set-scalar-controls m 2.0 50.0 30.0)))
        (check ok-act => 0)
        (check ok-sc => 0)
        (run-multistep-parity-check! m 24)
        (c-kont-model-destroy m)))

    (test-case "Qwen4-geometry multi-step (att_len 1..20) SwiGLU + pow2 NEON RMSNorm 0-ULP"
      (let ((m (c-kont-model-create 2 128 4 2 256 257 8 8502)))
        (run-multistep-parity-check! m 20)
        (c-kont-model-destroy m)))

    (test-case "Deterministic RMSNorm + GEMM batch invariance across chunked, pow2, and prime dims"
      (check (c-kont-verify-batch-invariance-f32 96 4) => 1)
      (check (c-kont-verify-batch-invariance-f32 128 4) => 1)
      (check (c-kont-verify-batch-invariance-f32 137 4) => 1))))
