;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for the Batch-Aware Superstage Fusion Admission Gate
;;; (`SuperstageFusionBatchGateLaw.lean`, `superstage_fusion_batch_gate_spec.qnt`).

(import :std/test
        (only-in :tao3k/kontinuum/std/decoding/objects
                 superstage-fusion-batch-admissible?))

(export superstage-fusion-batch-gate-pbt-test)

(def superstage-fusion-batch-gate-pbt-test
  (test-suite "superstage-fusion-batch-gate-pbt"

    (test-case "non-positive batch widths strictly fail closed"
      (for-each
        (lambda (b)
          (check (superstage-fusion-batch-admissible? b) => #f))
        '(-100 -8 -1 0)))

    (test-case "narrow decode/verify waves 1..4 are strictly admitted"
      (for-each
        (lambda (b)
          (check (superstage-fusion-batch-admissible? b) => #t))
        '(1 2 3 4)))

    (test-case "wide speculative and prefill waves >= 5 strictly fail closed"
      (for-each
        (lambda (b)
          (check (superstage-fusion-batch-admissible? b) => #f))
        '(5 6 7 8 9 12 16 24 32 64 128 512)))

    (test-case "downward closure holds for all 1 <= b1 <= b2 <= 64"
      (do ((b1 1 (fx+ b1 1))) ((fx> b1 64))
        (do ((b2 b1 (fx+ b2 1))) ((fx> b2 64))
          (when (superstage-fusion-batch-admissible? b2)
            (check (superstage-fusion-batch-admissible? b1) => #t)))))))
