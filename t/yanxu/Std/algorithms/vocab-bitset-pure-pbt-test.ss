;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Hermetic PBT for Vocabulary Bitset Masking & Fail-Closed Masked Argmax
;;; (`std/algorithms/vocab-bitset.ss`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/vocab-bitset)

(export vocab-bitset-pure-pbt-test)

(def vocab-bitset-pure-pbt-test
  (test-suite "Std.algorithms.vocab-bitset Pure Vocab Bitset & Masked Argmax PBT"

    (test-case "Creation bounds, set-all tail masking, allow/ban bounds, and popcount"
      (check (vocab-bitset-create 0) => #f)
      (check (vocab-bitset-create -4) => #f)
      ;; 130 tokens spans 3 words (64 + 64 + 2 tail bits)
      (let ((bs (vocab-bitset-create 130)))
        (check (vocab-bitset-n-words bs) => 3)
        (check (vocab-bitset-has-any? bs) => 0)
        (check (vocab-bitset-popcount bs) => 0)
        (vocab-bitset-set-all! bs)
        (check (vocab-bitset-has-any? bs) => 1)
        (check (vocab-bitset-popcount bs) => 130)
        (check (vocab-bitset-allows? bs 0) => 1)
        (check (vocab-bitset-allows? bs 129) => 1)
        (check (vocab-bitset-allows? bs 130) => 0)
        (check (vocab-bitset-allows? bs -1) => 0)
        (check (vocab-bitset-allows? #f 999) => 1)
        ;; Ban & re-allow in word 2 + OOB calls are safe no-ops
        (vocab-bitset-ban! bs 129)
        (vocab-bitset-ban! bs -1)
        (vocab-bitset-ban! bs 200)
        (check (vocab-bitset-allows? bs 129) => 0)
        (check (vocab-bitset-popcount bs) => 129)
        (vocab-bitset-allow! bs 129)
        (vocab-bitset-allow! bs -1)
        (vocab-bitset-allow! bs 200)
        (check (vocab-bitset-allows? bs 129) => 1)
        (check (vocab-bitset-popcount bs) => 130)
        (vocab-bitset-clear-all! bs)
        (check (vocab-bitset-has-any? bs) => 0)
        (check (vocab-bitset-popcount bs) => 0)
        ;; Exact multiple-of-64 vocab size (`rem == 0`)
        (let ((bs64 (vocab-bitset-create 64)))
          (vocab-bitset-set-all! bs64)
          (check (vocab-bitset-popcount bs64) => 64))
        (vocab-bitset-destroy! bs)))

    (test-case "Bitset intersection (empty vs non-empty) and invalid handle guards"
      (let ((a (vocab-bitset-create 130))
            (b (vocab-bitset-create 130))
            (d (vocab-bitset-create 130)))
        (vocab-bitset-allow! a 3)
        (vocab-bitset-allow! a 70)
        (vocab-bitset-allow! b 70)
        (vocab-bitset-allow! b 128)
        (vocab-bitset-intersect! d a b)
        (check (vocab-bitset-popcount d) => 1)
        (check (vocab-bitset-allows? d 70) => 1)
        (check (vocab-bitset-allows? d 3) => 0)
        (check (vocab-bitset-intersect-nonempty! d a b) => 1)
        (vocab-bitset-ban! b 70)
        (check (vocab-bitset-intersect-nonempty! d a b) => 0)
        (check (vocab-bitset-has-any? d) => 0)
        ;; Non-bitset handles fail closed
        (check (vocab-bitset-intersect-nonempty! #f a b) => 0)
        (check (vocab-bitset-has-any? #f) => 0)
        (check (vocab-bitset-popcount #f) => 0)
        (check (vocab-bitset-allows? 'bad 0) => 0)))

    (test-case "Fail-closed masked f32 argmax skips banned tokens and NaN/inf logits"
      (let* ((logits (make-f32vector 72 -5.0))
             (bs     (vocab-bitset-create 70)))
        (f32vector-set! logits 5 99.0)
        (f32vector-set! logits 67 3.5)
        (f32vector-set! logits 68 +nan.0)
        (f32vector-set! logits 69 +inf.0)
        (f32vector-set! logits 71 200.0)
        ;; Unmasked (`#f`) skips NaN/+inf and picks tok 5 (99.0) within vocab-size=70
        (check (vocab-bitset-apply-and-argmax-f32 #f logits 70) => 5)
        (check (vocab-bitset-apply-and-argmax-f32 #f logits 0) => -1)
        ;; Empty mask returns -1
        (check (vocab-bitset-apply-and-argmax-f32 bs logits 70) => -1)
        ;; Allow 67, 68 (NaN), 69 (+inf) while 5 (99.0) stays banned -> must select 67!
        (vocab-bitset-allow! bs 67)
        (vocab-bitset-allow! bs 68)
        (vocab-bitset-allow! bs 69)
        (check (vocab-bitset-apply-and-argmax-f32 bs logits 70) => 67)
        ;; Truncated `vocab-size = 68` excludes 68 & 69, still picks 67; `vocab-size = 67` returns -1
        (check (vocab-bitset-apply-and-argmax-f32 bs logits 68) => 67)
        (check (vocab-bitset-apply-and-argmax-f32 bs logits 67) => -1)
        ;; Negative-logit allowed tokens + descending order after a higher winner kills `(fx< bt 0)` mutations
        (let ((bs-neg (vocab-bitset-create 70))
              (lg-neg (make-f32vector 70 -10.0)))
          (f32vector-set! lg-neg 10 -2.0)
          (f32vector-set! lg-neg 12 -8.0)
          (vocab-bitset-allow! bs-neg 10)
          (vocab-bitset-allow! bs-neg 12)
          (check (vocab-bitset-apply-and-argmax-f32 bs-neg lg-neg 70) => 10))))))
