;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True-SMP Integration & Bit-Exact Parity Suite (ADR-0087):
;;;   1. 4-Query-Head Register-Shared EMMU Q8_0 KV Attention (kv_mul=4 & kv_mul=8)
;;;      multi-step (pos 0..23 crossing multi-block boundary) B=1 == B=4 0-ULP
;;;   2. 16-Wide Hardware NEON F16 KV Packer + 4-Head F16 KV Attention 0-ULP
;;;   3. Non-multiple-of-4 kv_mul=2 & kv_mul=6 mixed full-group4 + tail heads 0-ULP

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :std/test
        :tao3k/kontinuum/csrc/ffi)

(export gqa-group4-shared-kv-and-f16-pack-test)

(def (run-group4-parity! m steps)
  (let* ((a  (emmu-arena-create 192 (c-kont-model-kv-block-bytes m)))
         (e  (c-kont-engine-create "cpu" m a 8 64))
         (bc (c-kont-batch-ctx-create m 8 64))
         (s0 (emmu-seq-create a 64))
         (s1 (emmu-seq-create a 64))
         (s2 (emmu-seq-create a 64))
         (s3 (emmu-seq-create a 64))
         (s4 (emmu-seq-create a 64)))
    (let loop ((pos 0))
      (when (< pos steps)
        (let ((tok (+ 2 (modulo (* pos 13) 29))))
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
    (for-each emmu-seq-release-all! (list s0 s1 s2 s3 s4))
    (c-kont-batch-ctx-destroy bc)
    (c-kont-engine-destroy e)
    (check (emmu-arena-live-blocks a) => 0)
    (emmu-arena-destroy! a)))

(def gqa-group4-shared-kv-and-f16-pack-test
  (test-suite "4-Query-Head Register-Shared EMMU KV Group Attention & 16-Wide F16 KV Packer"
    (test-case "Gemma-4 kv_mul=8 (8 Q heads / 1 KV head) Q8_0 KV multi-block 0-ULP"
      (let* ((m (c-kont-model-create 2 256 8 1 384 191 8 8701))
             (ok-act (c-kont-model-set-ffn-act-kind m 1))
             (ok-sc  (c-kont-model-set-scalar-controls m 2.0 50.0 30.0))
             (ok-kv  (c-kont-model-set-kv-dtype m 6))) ;; KONT_DTYPE_Q8_0
        (check ok-act => 0)
        (check ok-sc => 0)
        (check ok-kv => 0)
        (run-group4-parity! m 24)
        (c-kont-model-destroy m)))

    (test-case "Qwen4 kv_mul=4 (8 Q heads / 2 KV heads) F16 KV 16-wide packer + group4 0-ULP"
      (let* ((m (c-kont-model-create 2 256 8 2 512 257 8 8702))
             (ok-kv (c-kont-model-set-kv-dtype m 1))) ;; KONT_DTYPE_F16
        (check ok-kv => 0)
        (run-group4-parity! m 24)
        (c-kont-model-destroy m)))

    (test-case "Mixed kv_mul=6 (6 Q heads / 1 KV head: 1 full group4 + 2 tail heads) Q8_0 0-ULP"
      (let* ((m (c-kont-model-create 2 192 6 1 256 131 8 8703))
             (ok-kv (c-kont-model-set-kv-dtype m 6)))
        (check ok-kv => 0)
        (run-group4-parity! m 20)
        (c-kont-model-destroy m)))))
