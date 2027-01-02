;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `DecoupledCalibrationBimodalRoiAndAsymSpanLaw.lean`:
;;;   1. Decoupled dual-regime diffusion calibration (`k <= 2` non-Frechet `cal-b2`
;;;      vs `k >= 3` Frechet-coupled `cal-fr`), eliminating cross-regime `eblk` starvation.
;;;   2. Bimodal In-RAM ROI fast-exit guard (`probe-waves >= 3` immune to early catastrophic
;;;      lockout while keeping 1-wave Shannon oracle-impossibility unconditional), aligned
;;;      `4 -> 8` quantum fill (`11800` bps), and swap-jitter outlier-clamped tau EWMA.
;;;   3. Asymmetric Root-Exact protected-span margin certification (fail-closed on stale
;;;      and high entropy; tightens narrow-margin bounded-entropy spans to `ArgmaxInvariant`).

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate
        :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification)

(export decoupled-cal-bimodal-roi-and-asym-span-pbt-test)

(def decoupled-cal-bimodal-roi-and-asym-span-pbt-test
  (test-suite "decoupled-cal-bimodal-roi-and-asym-span-pbt"

    (test-case "Part A: decoupled dual-regime calibration isolates B=2 from Frechet k>=3"
      ;; Selection isolation: k<=2 ignores Frechet scalar; k>=3 caps at 1.35x (88474)
      (check (dflash-decoupled-cal-select 2 0.72 114688 67009) => 114688)
      (check (dflash-decoupled-cal-select 2 0.72 114688 88474) => 114688)
      (check (dflash-decoupled-cal-select 4 0.72 114688 67009) => 67009)
      (check (dflash-decoupled-cal-select 8 0.72 147456 147456) => +dflash-frechet-cal-q16-max+)
      ;; Update isolation: B=2 wave leaves Frechet scalar bit-exact invariant
      (check (dflash-update-decoupled-frechet-cal-q16 74000 2 1.50 2) => 74000)
      ;; Frechet k>=3 update stays strictly <= 1.35x even on 100% acceptance
      (let ((fr1 (dflash-update-decoupled-frechet-cal-q16 86000 8 3.0 8)))
        (check (fx<= fr1 +dflash-frechet-cal-q16-max+) => #t)
        (check (fx>= fr1 65536) => #t))
      ;; B=2 OOD monotone retreat: real-acc == 1 never inflates cal-b2
      (for-each
        (lambda (prev)
          (let ((nxt (dflash-update-decoupled-b2-cal-q16 prev 1 1.65 4)))
            (check (fx<= nxt prev) => #t)
            (check (fx>= nxt 65536) => #t)))
        '(65536 80000 98304 120000 147456))
      ;; Live tree-builder test: crushed cal-fr=67009 does NOT starve B=2 when cal-b2=122880 (1.875x)
      (let* ((bd 8)
             (ht (make-u32vector (* bd 2) 10))
             (hm (make-f32vector (* bd 4) 0.0))
             (ot (make-s32vector 16 0))
             (op (make-s32vector 16 -1)))
        (do ((r 1 (fx+ r 1))) ((fx>= r bd))
          (u32vector-set! ht (fx* r 2) (+ 100 r))
          (u32vector-set! ht (+ (fx* r 2) 1) (+ 200 r))
          (f32vector-set! hm (fx* r 4) (if (fx= r 1) 0.32 0.15))
          (f32vector-set! hm (+ (fx* r 4) 1) 0.05))
        (let-values (((vn-shared _br1 _el1)
                      (dflash-build-entropy-tree! 42 ht hm bd ot op 8 4.0 25.0
                        (lambda (B) (cond ((fx<= B 2) 1.38) ((fx<= B 4) 1.95) (else 2.20)))
                        #f #f 0.02 0.60 1.0 67009 #f #t #f 0.65))
                     ((vn-decoupled _br2 _el2)
                      (dflash-build-entropy-tree! 42 ht hm bd ot op 8 4.0 25.0
                        (lambda (B) (cond ((fx<= B 2) 1.38) ((fx<= B 4) 1.95) (else 2.20)))
                        #f #f 0.02 0.60 1.0 67009 #f #t #f 0.65 122880)))
          (check vn-shared => 1)
          (check vn-decoupled => 2))))

    (test-case "Part B: bimodal In-RAM ROI gate, aligned 4->8 ratio, and outlier-clamped tau"
      ;; Bimodal In-RAM (probe-waves=4) rejects early catastrophic fast-exit, Over-RAM (<=2) preserves it
      (check (speculative-roi-catastrophic-loss-fast-exit? 2 8 62.0 1.0 25.0 4) => #f)
      (check (speculative-roi-catastrophic-loss-fast-exit? 3 8 62.0 1.0 25.0 3) => #f)
      (check (speculative-roi-catastrophic-loss-fast-exit? 2 4 417000.0 1.0 106000.0 2) => #t)
      (check (speculative-roi-catastrophic-loss-fast-exit? 2 4 417000.0 1.0 106000.0) => #t)
      ;; Live InramDflashSpeculativeRoiPolicy gate survives 2 early misses without 8-wave lockout
      (let ((g (make-speculative-roi-gate-from-policy InramDflashSpeculativeRoiPolicy.)))
        (speculative-roi-gate-observe! g #t 1 5.0 55.0 0.0 25.0 #f #t 4)
        (speculative-roi-gate-observe! g #t 1 5.0 55.0 0.0 25.0 #f #t 4)
        (check (speculative-roi-gate-in-cooldown? g) => #f))
      ;; Wave-1 Shannon oracle-impossibility still trips immediately even for bimodal policy
      (let ((g (make-speculative-roi-gate-from-policy InramDflashSpeculativeRoiPolicy.)))
        (speculative-roi-gate-observe! g #t 1 10.0 240.0 0.0 25.0 #f #t 4)
        (check (speculative-roi-gate-in-cooldown? g) => #t))
      ;; Aligned Wave-1 4->8 prior ratio & v2 ratio ceiling (rejects Over-RAM 1.25x)
      (let ((t4 (dflash-init-tau-for-regime #t #t 0 4))
            (t8 (dflash-init-tau-for-regime #t #t 0 8))
            (r48 (dflash-adaptive-quantum-ratio-bps-v2 4 8)))
        (check r48 => 11800)
        (check (fl<= (fl* t8 10000.0) (fl* t4 (exact->inexact r48))) => #t)
        (check (dflash-quantum-fill-width 4 8 2000 2500 2500 3200 150 r48) => 4))
      ;; Single-wave swap-jitter tau spike clamped to <= 1.35x innovation
      (let* ((v (f64vector 1.94 1.94 2.20))
             (nxt (dflash-cert-stratified-tau-update! v 0 4.30)))
        (check (fl<= nxt 2.08) => #t)
        (check (fl>= nxt 1.94) => #t)))

    (test-case "Part C: asymmetric root-exact protected-span margin certification"
      ;; Fresh bounded-entropy narrow margin (< 250 and < 1000) tightens to ArgmaxInvariant (1), no cliff
      (for-each
        (lambda (mrg)
          (let-values (((g e d) (asymmetric-root-exact-span-next-cert-state #t 0 0 2 0 #t #t 1200 mrg)))
            (check g => +stream-cert-rank-argmax+)
            (check e => +stream-cert-rank-argmax+)
            (check d => 0)))
        '(0 50 120 249 400 999))
      ;; Stale sensor or high entropy (> 3500) still fails-closed 0-wave to ZeroUlpExact (2)
      (let-values (((g1 e1 _d1) (asymmetric-root-exact-span-next-cert-state #t 1 0 2 0 #t #f 500 2500))
                   ((g2 e2 _d2) (asymmetric-root-exact-span-next-cert-state #t 1 0 2 0 #t #t 3600 2500))
                   ((g3 e3 _d3) (asymmetric-root-exact-span-next-cert-state #f 0 0 2 0 #t #t 500 2500)))
        (check e1 => +stream-cert-rank-zero-ulp+)
        (check e2 => +stream-cert-rank-zero-ulp+)
        (check e3 => +stream-cert-rank-zero-ulp+))
      ;; Explicit ZeroUlpExact caller floor (>= 2) stays strictly 2
      (let-values (((g4 e4 _d4) (asymmetric-root-exact-span-next-cert-state #t 2 2 2 4 #t #t 400 4500)))
        (check e4 => +stream-cert-rank-zero-ulp+)))))
