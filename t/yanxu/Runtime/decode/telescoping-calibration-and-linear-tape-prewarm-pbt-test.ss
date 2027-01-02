;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for:
;;;   1. Monotone Telescoping Stochastic-Dominance Calibration
;;;      (`telescoping-calibrated-el-milli` & `telescoping-calibrated-el` & `build-entropy-tree!`)
;;;   2. Complete Linear-Plan & Shortlist Tape Prewarm Closure
;;;      (`silence-warm-linear-plan-prewarm-admissible?`,
;;;       `silence-warm-shortlist-prewarm-widths`,
;;;       `silence-warm-shortlist-prewarm-positions`)

(import :std/test
        :tao3k/kontinuum/std/decoding/objects
        (only-in :tao3k/kontinuum/std/decoding/features/dflash/tree-builder
                 calibrated-diffusion-el
                 telescoping-calibrated-el
                 build-entropy-tree!
                 create-tree-scratch)
        (only-in :tao3k/kontinuum/runtime/residency/features/silence-warm/lifecycle
                 silence-warm-linear-plan-prewarm-admissible?
                 silence-warm-shortlist-prewarm-widths
                 silence-warm-shortlist-prewarm-positions))

(export telescoping-calibration-and-linear-tape-prewarm-pbt-test)

(def telescoping-calibration-and-linear-tape-prewarm-pbt-test
  (test-suite "Telescoping Calibration & Linear/Shortlist Tape Prewarm Closure PBT"

    (test-case "Section 1a: integer telescoping-calibrated-el-milli enforces stochastic dominance & bounds"
      (check (fx= (telescoping-calibrated-el-milli 1700 1700 700 1 88474 66640) 1000) => #t)
      ;; Concrete cliff elimination witness (matches Lean Theorem 9)
      (let ((e2 (telescoping-calibrated-el-milli 1700 1700 700 2 88474 66640))
            (e3 (telescoping-calibrated-el-milli 1700 1850 700 3 88474 66640))
            (e8 (telescoping-calibrated-el-milli 1700 2600 700 8 88474 66640)))
        (check (fx< e2 e3) => #t)
        (check (fx< e3 e8) => #t))
      ;; Exhaustive grid over (p1, rawEl2, k1 <= k2, calB2, calFr)
      (for-each
        (lambda (p1)
          (for-each
            (lambda (r2)
              (for-each
                (lambda (cb2)
                  (for-each
                    (lambda (cfr)
                      (let lp ((k 2) (prev-raw r2) (prev-val 1000))
                        (when (fx<= k 16)
                          (let* ((rk (fxmin (fx* k 1000) (fx+ prev-raw 180)))
                                 (v  (telescoping-calibrated-el-milli r2 rk p1 k cb2 cfr)))
                            (check (fx>= v 1000) => #t)
                            (check (fx<= v (fx* k 1000)) => #t)
                            (when (fx> k 2)
                              (check (fx>= v prev-val) => #t))
                            (when (fx< p1 300)
                              (check (fx= v rk) => #t))
                            (lp (fx+ k 1) rk v)))))
                    '(65536 66640 78643 88474)))
                '(65536 75366 88474 95027)))
            '(1000 1400 1700 1950)))
        '(150 299 300 650 880)))

    (test-case "Section 1b: flonum telescoping-calibrated-el eliminates k=2 -> k=3 cliff & matches B=2"
      ;; Exact B=2 identity with calibrated-diffusion-el
      (for-each
        (lambda (r2)
          (for-each
            (lambda (cb2)
              (let ((a (telescoping-calibrated-el r2 r2 0.72 2 0.65 cb2 66640))
                    (b (calibrated-diffusion-el r2 0.72 2 cb2 95027)))
                (check (fl< (flabs (fl- a b)) 1e-9) => #t)))
            '(65536 75366 88474 95027)))
        '(1.0 1.45 1.72 1.98))
      ;; Stochastic dominance even when calB2 = 1.45x >> calFr = 1.017x
      (let ((e2 (telescoping-calibrated-el 1.70 1.70 0.70 2 0.65 95027 66640))
            (e3 (telescoping-calibrated-el 1.70 1.85 0.70 3 0.65 95027 66640))
            (e4 (telescoping-calibrated-el 1.70 2.25 0.70 4 0.65 95027 66640))
            (e8 (telescoping-calibrated-el 1.70 2.90 0.70 8 0.65 95027 66640)))
        (check (fl< e2 e3) => #t)
        (check (fl< e3 e4) => #t)
        (check (fl< e4 e8) => #t))
      ;; Low-p1 (< 0.30) fails closed strictly to raw-el-k
      (let ((e4-lo (telescoping-calibrated-el 1.25 1.55 0.25 4 0.65 95027 88474)))
        (check (fl< (flabs (fl- e4-lo 1.55)) 1e-9) => #t)))

    (test-case "Section 1c: build-entropy-tree! escapes B=2 trap under calB2 > calFr on flat BM=8 tau"
      (let* ((bd 8)
             (host-toks (make-u32vector (* bd 2) 100))
             (host-meta (make-f32vector (* bd 4) 0.0))
             (out-toks  (make-s32vector 16 0))
             (out-pars  (make-s32vector 16 -1))
             (sc        (create-tree-scratch 16 16))
             (probs     '#f32(1.0 0.72 0.62 0.56 0.52 0.48 0.44 0.40)))
        (do ((r 0 (fx+ r 1))) ((fx>= r bd))
          (u32vector-set! host-toks (fx* r 2) (fx+ 200 r))
          (u32vector-set! host-toks (fx+ (fx* r 2) 1) (fx+ 500 r))
          (f32vector-set! host-meta (fx* r 4) (f32vector-ref probs r))
          (f32vector-set! host-meta (fx+ (fx* r 4) 1) 0.08))
        (let-values (((vn _br _el)
                      (build-entropy-tree!
                        42 host-toks host-meta bd out-toks out-pars 8 2.4 32.0
                        (lambda (B)
                          (cond ((fx<= B 2) 1.40)
                                ((fx<= B 4) 1.56)
                                (else 1.72)))
                        #t #f 0.02 0.25 1.0 66640 #f #t sc 0.65 88474 #t)))
          ;; With telescoping calibration, flat BM=8 tau promotes strictly past B=2 to B=8!
          (check (fx= vn 8) => #t))))

    (test-case "Section 2: linear-plan and shortlist prewarm closure invariants"
      ;; Linear-plan prewarm admits all 1..8 and rejects 0 and >8
      (check (silence-warm-linear-plan-prewarm-admissible? 0) => #f)
      (do ((bw 1 (fx+ bw 1))) ((fx> bw 8))
        (check (silence-warm-linear-plan-prewarm-admissible? bw) => #t))
      (check (silence-warm-linear-plan-prewarm-admissible? 9) => #f)
      (check (silence-warm-linear-plan-prewarm-admissible? 16) => #f)
      ;; Shortlist prewarm covers all candidate widths 1..8, 10, 12, 16 and all 6 attention-regime horizons
      (check (silence-warm-shortlist-prewarm-widths) => '(1 2 3 4 5 6 7 8 10 12 16))
      (check (silence-warm-shortlist-prewarm-positions) => '(0 256 400 520 1088 2048)))))
