;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT Suite: Vectorized 4-Wide BF16 Context Grounding, Symmetric Direct-B=1
;;; Baseline ROI Accounting, Async Stash-Cap FIFO Flush Safety, and Adaptive Bounded
;;; Exponential In-RAM Entropy-Block Backoff.
;;;
;;; Mirrors `VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` &
;;; `vectorized_bf16_ground_symmetric_roi_and_adaptive_eblk_spec.qnt`.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/decoding/interface
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate)

(export vectorized-bf16-ground-symmetric-roi-and-adaptive-eblk-pbt-test)

(def vectorized-bf16-ground-symmetric-roi-and-adaptive-eblk-pbt-test
  (test-suite "vectorized-bf16-ground-symmetric-roi-and-adaptive-eblk"
    (test-case "BF16 width-bucket monotonicity, small-g m8 avoidance, and v4 alignment safety"
      ;; Exact width bucket mapping across 1..8
      (for-each
        (lambda (p)
          (let* ((g (car p))
                 (exp-b (cadr p))
                 (exp-r (caddr p))
                 (b (std-decoding-bf16-ground-width-bucket g))
                 (r (std-decoding-bf16-ground-rows-per-tg b)))
            (check b => exp-b)
            (check (dflash-bf16-ground-width-bucket g) => exp-b)
            (check r => exp-r)
            (check (dflash-bf16-ground-rows-per-tg b) => exp-r)
            (check (<= g b) => #t)
            (check (<= b 8) => #t)))
        '((1 1 8) (2 2 8) (3 4 8) (4 4 8) (5 8 4) (6 8 4) (7 8 4) (8 8 4)))
      ;; Monotonicity across all pairs
      (do ((g1 0 (+ g1 1))) ((> g1 10))
        (do ((g2 g1 (+ g2 1))) ((> g2 10))
          (check (<= (std-decoding-bf16-ground-width-bucket g1)
                     (std-decoding-bf16-ground-width-bucket g2)) => #t)))
      ;; 4-wide BF16 admissibility: fails closed on missing PSO, K=0, or K % 4 != 0
      (check (std-decoding-bf16-v4-admissible? #t 16896) => #t)
      (check (std-decoding-bf16-v4-admissible? #t 2816) => #t)
      (check (dflash-bf16-v4-admissible? #t 4) => #t)
      (check (std-decoding-bf16-v4-admissible? #f 16896) => #f)
      (check (std-decoding-bf16-v4-admissible? #t 0) => #f)
      (check (std-decoding-bf16-v4-admissible? #t 1022) => #f)
      (check (std-decoding-bf16-v4-admissible? #t 3) => #f))

    (test-case "Symmetric B=1 baseline ROI law: Over-RAM identity, In-RAM bounded [1.0x, 1.25x], no false eviction"
      ;; Over-RAM strict identity (zero drift)
      (for-each
        (lambda (b1)
          (for-each
            (lambda (gr)
              (check (std-decoding-symmetric-roi-base-b1-us #f b1 gr) => b1)
              (check (fl= (dflash-symmetric-roi-base-b1-ms
                            #f (exact->inexact (/ b1 1000.0)) (exact->inexact (/ gr 1000.0)))
                          (exact->inexact (/ b1 1000.0))) => #t))
            '(0 600 1200 4000 10000)))
        '(15800 22000 60000))
      ;; In-RAM strictly bounded in [raw, 1.25 * raw] and eliminates false eviction at 56 tok/s
      (for-each
        (lambda (p)
          (let* ((raw (car p))
                 (gr  (cadr p))
                 (eff (std-decoding-symmetric-roi-base-b1-us #t raw gr)))
            (check (>= eff raw) => #t)
            (check (<= eff (quotient (* 5 raw) 4)) => #t)))
        '((15880 0) (15880 1200) (15880 2200) (15880 9000) (20000 5000)))
      ;; Concrete regression case: 15.88ms GPU B=1 + 1.2ms ground = 17.08ms; 17.83ms/tok spec (56.1 tok/s) MUST NOT evict!
      (let* ((eff-ms (dflash-symmetric-roi-base-b1-ms #t 15.88 1.20))
             (g (make-speculative-roi-gate-from-policy InramDflashSpeculativeRoiPolicy.)))
        (check (> eff-ms 17.0) => #t)
        (check (<= eff-ms 19.85) => #t)
        (do ((w 0 (+ w 1))) ((>= w 12))
          (speculative-roi-gate-observe! g #t 3 5.0 48.49 0.0 eff-ms #f #t 8))
        (check (speculative-roi-gate-in-cooldown? g) => #f))
      ;; Genuine slow drafter (25.0 ms/tok >> 1.12 * 17.08) STILL evicts cleanly
      (let* ((eff-ms (dflash-symmetric-roi-base-b1-ms #t 15.88 1.20))
             (g (make-speculative-roi-gate-from-policy InramDflashSpeculativeRoiPolicy.)))
        (do ((w 0 (+ w 1))) ((>= w 10))
          (speculative-roi-gate-observe! g #t 2 5.0 45.0 0.0 eff-ms #f #t 8))
        (check (speculative-roi-gate-in-cooldown? g) => #t)))

    (test-case "Async stash-cap serial FIFO flush admissibility fail-closed"
      (check (std-decoding-async-stash-cap-flush-admissible? #t #t #t 4 4) => #t)
      (check (dflash-async-stash-cap-flush-admissible? #t #t #t 5 4) => #t)
      (check (std-decoding-async-stash-cap-flush-admissible? #t #t #t 3 4) => #f)
      (check (std-decoding-async-stash-cap-flush-admissible? #f #t #t 4 4) => #f)
      (check (std-decoding-async-stash-cap-flush-admissible? #t #f #t 4 4) => #f)
      (check (std-decoding-async-stash-cap-flush-admissible? #t #t #f 4 4) => #f)
      (check (std-decoding-async-stash-cap-flush-admissible? #t #t #t 4 0) => #f))

    (test-case "Adaptive bounded exponential In-RAM eblk backoff (trigger=2, 3->6->12->12) and reset"
      ;; Episode 1: consec 0 -> (1, 0, 0), consec 1 -> (0, 3, 3)
      (let-values (((c1 p1 cur1) (dflash-inram-eblk-backoff-next #t 0 0)))
        (check (list c1 p1 cur1) => '(1 0 0))
        (let-values (((c2 p2 cur2) (dflash-inram-eblk-backoff-next #t c1 cur1)))
          (check (list c2 p2 cur2) => '(0 3 3))
          ;; Episode 2: consec 0 -> (1, 0, 3), consec 1 -> (0, 6, 6)
          (let-values (((c3 p3 cur3) (dflash-inram-eblk-backoff-next #t c2 cur2)))
            (check (list c3 p3 cur3) => '(1 0 3))
            (let-values (((c4 p4 cur4) (dflash-inram-eblk-backoff-next #t c3 cur3)))
              (check (list c4 p4 cur4) => '(0 6 6))
              ;; Episode 3: consec 1 -> (0, 12, 12)
              (let-values (((c5 p5 cur5) (dflash-inram-eblk-backoff-next #t 1 cur4)))
                (check (list c5 p5 cur5) => '(0 12 12))
                ;; Episode 4: ceiling stays 12 (bounded liveness!)
                (let-values (((c6 p6 cur6) (dflash-inram-eblk-backoff-next #t 1 cur5)))
                  (check (list c6 p6 cur6) => '(0 12 12)))
                ;; Verified wave immediately resets all state to (0, 0, 0)
                (let-values (((cr pr curr) (dflash-inram-eblk-backoff-next #f 1 cur5)))
                  (check (list cr pr curr) => '(0 0 0))))))))
      ;; Tier-1 calm wakeup triggers at <= 900 mbits, ignores > 900 or invalid
      (check (dflash-inram-eblk-pause-wakeup? 12 #t 900) => #t)
      (check (dflash-inram-eblk-pause-wakeup? 12 #t 300) => #t)
      (check (dflash-inram-eblk-pause-wakeup? 12 #t 901) => #f)
      (check (dflash-inram-eblk-pause-wakeup? 12 #f 200) => #f)
      (check (dflash-inram-eblk-pause-wakeup? 0 #t 200) => #f))

    (test-case "Yuanxu Std.Decoding facade exposes all new Tier-1 laws"
      (let ((ex (.@ (.@ Decoding core) exports)))
        (check ((.@ ex bf16-width-bucket) 3) => 4)
        (check ((.@ ex bf16-rows-per-tg) 4) => 8)
        (check ((.@ ex bf16-v4-admissible?) #t 16896) => #t)
        (check ((.@ ex symmetric-roi-base-b1) #t 16000 1200) => 17200)
        (check ((.@ ex async-stash-cap-admit?) #t #t #t 4 4) => #t)
        (let-values (((c p cur) ((.@ ex inram-eblk-backoff-next) #t 1 3)))
          (check (list c p cur) => '(0 6 6)))))))
