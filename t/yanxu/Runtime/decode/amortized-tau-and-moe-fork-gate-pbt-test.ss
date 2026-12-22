;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for:
;;;   1. Quantum-Amortized Pre-Draft & Prefetch Effective Tau Law,
;;;   2. Sparse-MoE Expert-Union-Aware Speculative Tree Fork Admission,
;;;   3. Pressure-Gated In-RAM Grouped-GEMM Silence-Warm Prime Batch Law.

(import :std/test
        (only-in :tao3k/kontinuum/std/decoding/objects
                 effective-predraft-tau-milli
                 predraft-h-cap-mbits
                 prefetch-h-cap-mbits
                 moe-aware-fork-prob-floor-milli
                 moe-aware-max-forks)
        (only-in :tao3k/kontinuum/std/decoding/features/dflash/tree-builder
                 adaptive-max-forks
                 adaptive-fork-prob-floor
                 moe-aware-fork-prob-floor
                 build-entropy-tree!)
        (only-in :tao3k/kontinuum/runtime/residency/features/silence-warm/lifecycle
                 silence-warm-effective-inram-prime-batch
                 silence-warm-grouped-gemm-prime-batch))

(export amortized-tau-and-moe-fork-gate-pbt-test)

(def amortized-tau-and-moe-fork-gate-pbt-test
  (test-suite "Amortized Tau, MoE-Aware Fork Gate, and Grouped-GEMM Prime Laws"
    (test-case "effective-predraft-tau-milli narrow preservation, wide amortization, and steep fail-closed"
      (check (effective-predraft-tau-milli 1866 2270 2) => 1866)
      (check (effective-predraft-tau-milli 1866 2270 4) => 1866)
      (check (effective-predraft-tau-milli 1866 2270 7) => 1866)
      (check (effective-predraft-tau-milli 1866 0 8) => 1866)
      (let ((eff (effective-predraft-tau-milli 1866 2270 8)))
        (check eff => 1248)
        (check (predraft-h-cap-mbits eff) => 2100)
        (check (prefetch-h-cap-mbits eff) => 1950))
      ;; Steep wide tau8 fails closed to steep clamp (1750 mbits)
      (let ((eff-steep (effective-predraft-tau-milli 1600 2728 8)))
        (check (fx>= eff-steep 1500) => #t)
        (check (predraft-h-cap-mbits eff-steep) => 1750)
        (check (prefetch-h-cap-mbits eff-steep) => 1750))
      ;; Exhaustive grid monotonicity and prefetch <= predraft coherence
      (for-each
        (lambda (t2)
          (for-each
            (lambda (t8)
              (for-each
                (lambda (blk)
                  (let* ((e0 (effective-predraft-tau-milli t2 t8 blk))
                         (e1 (effective-predraft-tau-milli (fx+ t2 100) (fx+ t8 100) blk)))
                    (check (fx<= e0 t2) => #t)
                    (when (fx> t8 0)
                      (check (fx<= e0 e1) => #t))
                    (check (fx<= (prefetch-h-cap-mbits e0) (predraft-h-cap-mbits e0)) => #t)
                    (check (fx<= (prefetch-h-cap-mbits e0) 1950) => #t)))
                '(2 4 8 16)))
            '(0 1600 2270 2500 2728 3600)))
        '(1100 1350 1500 1866 2200)))

    (test-case "moe-aware fork floor & max-forks preserve dense identity and bound MoE spine"
      (for-each
        (lambda (p0)
          ;; Disabled branching fails closed identically
          (check (moe-aware-fork-prob-floor-milli p0 #f #f) => 1010)
          (check (moe-aware-fork-prob-floor-milli p0 #f #t) => 1010)
          (check (moe-aware-max-forks p0 #f #f) => 0)
          (check (moe-aware-max-forks p0 #f #t) => 0)
          ;; Dense identity
          (check (moe-aware-max-forks p0 #t #f) => (adaptive-max-forks p0 #t))
          (check (fl< (flabs (fl- (moe-aware-fork-prob-floor p0 #t #f)
                                  (adaptive-fork-prob-floor p0 #t)))
                      1e-6) => #t)
          ;; MoE strictly more selective & preserves >= 7 spine slots at B=8
          (check (fx>= (moe-aware-fork-prob-floor-milli p0 #t #t)
                       (moe-aware-fork-prob-floor-milli p0 #t #f)) => #t)
          (check (fx<= (moe-aware-max-forks p0 #t #t)
                       (moe-aware-max-forks p0 #t #f)) => #t)
          (check (fx<= (moe-aware-max-forks p0 #t #t) 1) => #t))
        '(100 400 699 700 850 919 920 990)))

    (test-case "build-entropy-tree! suppresses low-prob prose forks on MoE while admitting high-prob syntax forks"
      (let* ((bd 8)
             (ht-prose (make-u32vector (* bd 2) 0))
             (hm-prose (make-f32vector (* bd 4) 0.0))
             (ht-code  (make-u32vector (* bd 2) 0))
             (hm-code  (make-f32vector (* bd 4) 0.0))
             (out-t    (make-s32vector 16 0))
             (out-p    (make-s32vector 16 -1))
             (tau-fn   (lambda (B) (cond ((fx<= B 2) 1.8) ((fx<= B 4) 2.1) (else 2.25)))))
        ;; Prose fixture: moderate p0 = 0.65, weak top-2 forks p1 = 0.16 (< 0.26 MoE floor, >= 0.10 dense floor)
        (do ((r 1 (fx+ r 1))) ((fx>= r bd))
          (u32vector-set! ht-prose (fx* r 2) (fx+ 100 r))
          (u32vector-set! ht-prose (fx+ (fx* r 2) 1) (fx+ 200 r))
          (f32vector-set! hm-prose (fx* r 4) 0.65)
          (f32vector-set! hm-prose (fx+ (fx* r 4) 1) 0.16))
        ;; Code fixture: competitive top-2 branch at slot 1 (p0 = 0.55, p1 = 0.34 >= 0.26)
        (do ((r 1 (fx+ r 1))) ((fx>= r bd))
          (u32vector-set! ht-code (fx* r 2) (fx+ 300 r))
          (u32vector-set! ht-code (fx+ (fx* r 2) 1) (fx+ 400 r))
          (f32vector-set! hm-code (fx* r 4) (if (fx= r 1) 0.55 0.72))
          (f32vector-set! hm-code (fx+ (fx* r 4) 1) (if (fx= r 1) 0.34 0.12)))
        (let-values (((vn-d br-d _el-d)
                      (build-entropy-tree! 10 ht-prose hm-prose bd out-t out-p 8 2.0 22.0 tau-fn #t #t 0.02 0.60 1.0 65536 #f #t #f 0.72 -1 #f))
                     ((vn-m br-m _el-m)
                      (build-entropy-tree! 10 ht-prose hm-prose bd out-t out-p 8 2.0 22.0 tau-fn #t #t 0.02 0.60 1.0 65536 #f #t #f 0.72 -1 #t))
                     ((vn-c br-c _el-c)
                      (build-entropy-tree! 10 ht-code hm-code bd out-t out-p 8 2.0 22.0 tau-fn #t #t 0.02 0.60 1.0 65536 #f #t #f 0.72 -1 #t)))
          ;; Dense prose forks (> 0), MoE prose suppresses weak 0.16 forks (= 0)
          (check (fx> br-d 0) => #t)
          (check br-m => 0)
          (check vn-m => 8)
          ;; MoE code admits the strong 0.34 fork (= 1) while preserving 7 spine nodes
          (check br-c => 1)
          (check vn-c => 8))))

    (test-case "silence-warm-grouped-gemm-prime-batch enters GG nominally and fails closed under pressure"
      (check (silence-warm-grouped-gemm-prime-batch 320 0 #t #t 512) => 20)
      (check (silence-warm-grouped-gemm-prime-batch 320 0 #t #t 20) => 20)
      (check (silence-warm-grouped-gemm-prime-batch 320 0 #t #t 16) => 8)
      (check (silence-warm-grouped-gemm-prime-batch 320 1 #t #t 512) => 8)
      (check (silence-warm-grouped-gemm-prime-batch 320 2 #f #t 512) => 8)
      (check (silence-warm-grouped-gemm-prime-batch 320 0 #t #f 512)
             => (silence-warm-effective-inram-prime-batch 320 0 #t 8)))))
