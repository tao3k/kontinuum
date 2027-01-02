;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Falsification Tests for Engineering Rules &
;;; POO Policies `ND-8a..8e` (`TightMoeZeroSpillColdPolicy.`):
;;;   - `ND-8a`: Two-stage pool-free prefix-immutable verify-tail union compaction
;;;   - `ND-8b`: Tight Sparse-MoE prefill compaction & pure-Attention cut coalescing
;;;   - `ND-8c`: Casing-polymorphic Title-Case & delimiter-balanced cold sub-slices (`<= 8`)
;;;   - `ND-8d`: Lazy demand-driven Cold-FPV PSO warmup guard
;;;   - `ND-8e`: Tight Sparse-MoE `Cold-FPV` tree node cap (`56`)
;;;   - `RED-NEG-ND8-1..8` constructive refutations

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/tight-moe-zero-spill-and-title-cold-subslice)

(export tight-moe-zero-spill-and-title-cold-subslice-pbt-test)

(def tight-moe-zero-spill-and-title-cold-subslice-pbt-test
  (test-suite "nd8-tight-moe-zero-spill-and-title-cold-subslice-pbt"
    (test-case "ND-8a: verify-union cap, composed floor dominance & RED-NEG-ND8-1..4"
      (check (nd8-verify-union-cap 29 48) => 48)
      (check (nd8-verify-union-cap 48 48) => 0)
      (check (nd8-verify-union-cap 0 48) => 0)
      (check (nd8-verify-composed-floor-q16 +nd8-verify-stage1-floor-q16+ +nd8-verify-stage2-floor-q16+) => 55552)
      (check (>= (nd8-verify-composed-floor-q16 +nd8-verify-stage1-floor-q16+ +nd8-verify-stage2-floor-q16+)
                 +nd8-prefix-hard-floor-q16+) => #t)
      ;; RED-NEG-ND8-1: ZeroUlpExactCert (alpha = 0) rejected
      (check (nd8-verify-union-fit-admissible? #t 0 29 48 24 64 60 35) => #f)
      (check (nd8-verify-row-shed-allowed? 0 30 24 #f #f 63488) => #f)
      ;; RED-NEG-ND8-2: prefix row (row-idx <= max-sp) rejected
      (check (nd8-verify-row-shed-allowed? 16076 24 24 #f #f 63488) => #f)
      (check (nd8-verify-row-shed-allowed? 16076 0 24 #f #f 63488) => #f)
      ;; RED-NEG-ND8-3: Top-1 or already-paid prefix expert rejected
      (check (nd8-verify-row-shed-allowed? 16076 30 24 #t #f 63488) => #f)
      (check (nd8-verify-row-shed-allowed? 16076 30 24 #f #t 63488) => #f)
      ;; RED-NEG-ND8-4: verify stage-2 floor breach rejected
      (check (nd8-verify-row-shed-allowed? 16076 30 24 #f #f 57343) => #f)
      (check (nd8-verify-row-shed-allowed? 16076 30 24 #f #f 57344) => #t))

    (test-case "ND-8a in-place verify-tail compaction: prefix-immutable, ZeroUlp exact & L1 preserved"
      (let* ((B 4) (K 4) (E 32) (stage-cap 5) (env-cap 4)
             ;; Prefix rows 0..1 use experts {0,1,2,3}; verify rows 2..3 add {4,5,6,7} -> U=8 > 5!
             (mk-ids (lambda () (u32vector 0 1 2 3  0 1 2 3  0 4 5 6  1 4 7 6)))
             (mk-ws  (lambda () (f32vector 0.5 0.25 0.15 0.10
                                           0.5 0.25 0.15 0.10
                                           0.70 0.24 0.03 0.03
                                           0.70 0.24 0.03 0.03))))
        ;; ZeroUlpExactCert (alpha = 0): zero mutation!
        (let ((ids0 (mk-ids)) (ws0 (mk-ws)))
          (let-values (((d0 r0 s0) (nd8-compact-verify-tail-union! B K E ids0 ws0 0 env-cap stage-cap 1 0)))
            (check d0 => 0)
            (check r0 => #f)
            (check s0 => 0)
            (check (equal? ids0 (mk-ids)) => #t)))
        ;; ArgmaxInvariantCert (alpha = 16076): prefix rows 0..1 bit-identical, verify tail compacted to <= 5!
        (let ((ids1 (mk-ids)) (ws1 (mk-ws)) (ref-ids (mk-ids)) (ref-ws (mk-ws)))
          (let-values (((d1 r1 s1) (nd8-compact-verify-tail-union! B K E ids1 ws1 16076 env-cap stage-cap 1 0)))
            (check (> d1 0) => #t)
            (check r1 => #t)
            (check s1 => 3) ;; shed {5, 7, 6} -> U drops from 8 -> 5 == stage-cap!
            ;; Prefix rows 0..1 strictly bit-identical!
            (do ((i 0 (+ i 1))) ((>= i 8))
              (check (u32vector-ref ids1 i) => (u32vector-ref ref-ids i))
              (check (fl= (f32vector-ref ws1 i) (f32vector-ref ref-ws i)) => #t))
            ;; Verify rows 2..3 preserve Top-1 (slot 0) and exact L1 weight sum == 1.0!
            (check (u32vector-ref ids1 8) => 0)
            (check (u32vector-ref ids1 12) => 1)
            (let ((s2 (+ (f32vector-ref ws1 8) (f32vector-ref ws1 9) (f32vector-ref ws1 10) (f32vector-ref ws1 11)))
                  (s3 (+ (f32vector-ref ws1 12) (f32vector-ref ws1 13) (f32vector-ref ws1 14) (f32vector-ref ws1 15))))
              (check (< (abs (- s2 1.0)) 1e-5) => #t)
              (check (< (abs (- s3 1.0)) 1e-5) => #t))))))

    (test-case "ND-8b: tight-MoE prefill compaction & pure-Attention cut coalescing + RED-NEG-ND8-5..6"
      (check (nd8-tight-prefill-union-admissible? #f 16076 88 29 48) => #t)
      (check (nd8-tight-prefill-union-admissible? #f 0 88 29 48) => #f)
      (check (nd8-tight-prefill-union-admissible? #t 16076 88 29 48) => #f)
      (check (nd8-tight-prefill-union-admissible? #f 16076 16 29 48) => #f)
      (check (nd8-tight-prefill-union-admissible? #f 16076 88 48 48) => #f)
      (check (nd8-pure-attn-cut-coalesce-admissible? #f 3 88 0 4096) => #t)
      (check (nd8-pure-attn-cut-coalesce-admissible? #t 3 88 0 4096) => #f)
      (check (nd8-pure-attn-cut-coalesce-admissible? #f 1 88 0 4096) => #f)
      (check (nd8-pure-attn-cut-coalesce-admissible? #f 3 100 4000 4096) => #f))

    (test-case "ND-8c..8e: Title-Case bounded sub-slices, lazy warmup & tight-MoE tree cap + POO inheritance"
      (check (nd8-title-case-clause-keys "Bus voltage: 340 Volts; Coolant flow rate: 14.5 mg/s.")
             => "Bus Voltage: 340 Volts; Coolant Flow Rate: 14.5 mg/s.")
      (let* ((cands '("Bus voltage: 340 Volts; Coolant flow rate: 14.5 mg/s."
                      "Bus voltage: 340 Volts\nCoolant flow rate: 14.5 mg/s"
                      "Voltage: 340 Volts\nCoolant flow rate: 14.5 mg/s"
                      "Bus voltage: 340 Volts; Flow rate: 14.5 mg/s."))
             (subs  (nd8-derive-cold-subslice-strings cands 8)))
        (check (<= (length subs) 8) => #t)
        (check (and (member "Bus Voltage: 340 Volts, Coolant Flow Rate: 14.5 mg/s" subs) #t) => #t)
        (check (and (member "Bus voltage: 340 Volts, Coolant flow rate: 14.5 mg/s." subs) #t) => #t))
      (check (nd8-title-subslice-count-bound 4 10 8) => 8)
      ;; ND-8d & RED-NEG-ND8-7
      (check (nd8-lazy-pso-warmup-required? #f #t) => #f)
      (check (nd8-lazy-pso-warmup-required? #t #f) => #f)
      (check (nd8-lazy-pso-warmup-required? #f #f) => #t)
      ;; ND-8e & RED-NEG-ND8-8
      (check (nd8-cold-fpv-effective-node-cap #t 29 24) => 56)
      (check (nd8-cold-fpv-effective-node-cap #t 29 29) => 64)
      (check (nd8-cold-fpv-effective-node-cap #f 29 24) => 64)
      (check (nd8-cold-fpv-effective-node-cap #t 64 24) => 64)
      ;; POO policy inheritance check
      (check (.@ TightMoeZeroSpillColdPolicy. tight-moe-tree-cap) => 56)
      (check (.@ TightMoeZeroSpillColdPolicy. tight-spine-adj-window) => 1))))
