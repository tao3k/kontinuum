;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Property-Based Verification Suite for ADR-0243 Campaign 2
;;; (Softcap-Raw Multi-Cut CEGAR + Router-Mass Certified Sparse MoE +
;;; Exact Top-2 Certified Margin Pruner & Affinity-Union Budget)
;;; (`t/yanxu/Runtime/decode/cegar-moe-certified-sparse-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/graph-ast/exact-lmhead-pruning-tiles
                 emit-exact-lmhead-pruning-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/graph-ast/exact-lloyd-lmhead-pruning-tiles
                 emit-exact-q40-lmhead-pruning-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/graph-ast/moe-router-mass-tiles
                 emit-moe-router-mass-tiles-ast)
        :tao3k/kontinuum/runtime/decode/cegar-early-exit-driver
        :tao3k/kontinuum/runtime/decode/moe-certified-sparse-driver)

(export cegar-moe-certified-sparse-pbt-test)

;; Pure-Scheme mathematical reference model of the GPU exact Top-2 margin lower bound:
;; Given exact logits `z[0..V-1]` and sound upper bounds `ub[v] >= z[v]`, seed `gamma <= max(z)`,
;; and `margin_slack >= 0`, proves:
;;   1. `certified_margin <= true_margin = z[v1] - z[v2]` ALWAYS (zero false positives!)
;;   2. If `true_margin <= margin_slack` (or overflow), `certified_margin == true_margin` (exact!)
;;   3. If `true_margin > margin_slack`, `certified_margin >= margin_slack` (zero false negatives!)
(def (%sim-top2-certified-margin zs ubs gamma slack max-surv)
  (let* ((V (vector-length zs))
         (surv (let lp ((v 0) (acc '()))
                 (if (= v V) (reverse acc)
                   (lp (+ v 1) (if (>= (vector-ref ubs v) (- gamma slack)) (cons v acc) acc)))))
         (ovf? (> (length surv) max-surv))
         (vis  (if ovf? (let lp ((v 0) (acc '())) (if (= v V) (reverse acc) (lp (+ v 1) (cons v acc)))) surv)))
    (let lp ((xs vis) (b1 -1e30) (i1 -1) (b2 -1e30))
      (if (null? xs)
        (let* ((bound2 (if ovf? b2 (max b2 (- gamma slack))))
               (cmrg   (max 0.0 (- b1 bound2))))
          (values i1 b1 cmrg ovf?))
        (let* ((v  (car xs))
               (zv (vector-ref zs v)))
          (cond
            ((> zv b1) (lp (cdr xs) zv v (if (and (>= i1 0) (not (= v i1))) (max b2 b1) b2)))
            ((and (not (= v i1)) (> zv b2)) (lp (cdr xs) b1 i1 zv))
            (else (lp (cdr xs) b1 i1 b2))))))))

(def (%exact-true-top2 zs)
  (let ((V (vector-length zs)))
    (let lp ((v 0) (b1 -1e30) (i1 -1) (b2 -1e30))
      (if (= v V)
        (values i1 b1 (- b1 b2))
        (let ((zv (vector-ref zs v)))
          (cond
            ((> zv b1) (lp (+ v 1) zv v (if (>= i1 0) (max b2 b1) b2)))
            ((> zv b2) (lp (+ v 1) b1 i1 zv))
            (else (lp (+ v 1) b1 i1 b2))))))))

(def cegar-moe-certified-sparse-pbt-test
  (test-suite "ADR-0243 Campaign 2: Softcap-Raw Multi-Cut CEGAR & Router-Mass Certified MoE"
    (test-case "1. POO AlgorithmContract compliance for MoECertifiedSparseDriver."
      (check (element? AlgorithmContract MoECertifiedSparseDriver.) => #t)
      (check (.@ MoECertifiedSparseDriver. feature-name) => 'moe-router-mass-certified-sparse)
      (check (.@ MoECertifiedSparseDriver. implementation-name) => 'router-mass-bound-surgical-reverify-and-union-budget)
      (check (.@ MoECertifiedSparseDriver. zero-ulp-exact?) => #t))

    (test-case "2. 5-Backend Portable Tile Lowering for mg_router_sel_mass_b and Top-2 Pruners"
      (for-each
        (lambda (L)
          (let ((rm  (emit-moe-router-mass-tiles-ast L))
                (q6  (emit-exact-lmhead-pruning-tiles-ast L))
                (q4  (emit-exact-q40-lmhead-pruning-tiles-ast L)))
            (check (length rm) => 1)
            (check (cadar rm) => 'mg_router_sel_mass_b)
            (check (length q6) => 16)
            (check (length q4) => 13)))
        (all-tile-lowerings)))

    (test-case "3. PBT Soundness & Completeness of Exact Top-2 Certified Margin Lower Bound"
      (let ((st 1234567))
        (let ((next-f (lambda ()
                        (set! st (modulo (+ (* st 1103515245) 12345) 2147483648))
                        (/ (exact->inexact (modulo st 10000)) 10000.0))))
          (do ((trial 0 (+ trial 1))) ((= trial 64))
            (let* ((V 128)
                   (zs  (make-vector V 0.0))
                   (ubs (make-vector V 0.0))
                   (slack (+ 1.0 (* 8.0 (next-f))))
                   (msurv (if (= (modulo trial 7) 0) 4 64)))
              (do ((v 0 (+ v 1))) ((= v V))
                (let* ((z (- (* 40.0 (next-f)) 10.0))
                       (e (* 3.0 (next-f))))
                  (vector-set! zs v z)
                  (vector-set! ubs v (+ z e))))
              (let-values (((ti1 tv1 tmrg) (%exact-true-top2 zs)))
                ;; Seed gamma is <= tv1 (e.g., exact value of a coarse winner)
                (let* ((gamma (- tv1 (* 0.5 (next-f)))))
                  (let-values (((ci1 cv1 cmrg ovf?) (%sim-top2-certified-margin zs ubs gamma slack msurv)))
                    ;; 0-ULP exact argmax
                    (check ci1 => ti1)
                    ;; Sound lower bound ALWAYS (`cmrg <= tmrg + 1e-6`)
                    (check (<= cmrg (+ tmrg 1e-6)) => #t)
                    ;; Complete: if `tmrg <= slack` or overflow, exact equality!
                    (when (or ovf? (<= tmrg slack))
                      (check (< (abs (- cmrg tmrg)) 1e-5) => #t))
                    ;; If `tmrg > slack`, certified margin is at least `slack`!
                    (when (> tmrg slack)
                      (check (>= cmrg (- slack 1e-5)) => #t))))))))))

    (test-case "4. Lean Theorem 10 (BT-2B) Router-Mass Margin Certification Predicate"
      ;; Positive certified cases
      (check (moe-margin-certified? 12.0 8.0 0.20 2.5) => #t)   ;; 12.0 > 3.2 and >= 2.5
      ;; Fail-closed low margin (catches RB-2B flips!)
      (check (moe-margin-certified? 1.38 8.0 0.20 2.5) => #f)   ;; 1.38 < 3.2 and < 2.5
      (check (moe-margin-certified? 0.47 8.0 0.20 2.5) => #f)
      ;; Boundary strict inequality (`margin == 2 * C * rho` MUST fail-closed!)
      (check (moe-margin-certified? 4.0 10.0 0.20 2.5) => #f)
      (check (moe-margin-certified? 4.01 10.0 0.20 2.5) => #t)
      ;; NaN / Inf / negative rho fail-closed!
      (check (moe-margin-certified? +nan.0 5.0 0.20 2.5) => #f)
      (check (moe-margin-certified? 20.0 -1.0 0.20 2.5) => #f)
      (check (moe-margin-certified? 20.0 +inf.0 0.20 2.5) => #f))

    (test-case "5. Lean Theorem 11 (BT-2B) Coupon-Collector Dominance & Affinity-Union AKB"
      ;; Coupon-collector explosion (`U = 28 >= 3 * 8` with kAcc = 2.0) loses to B=1
      (check (moe-coupon-collector-beats-b1? 10.0 1.1 8 28 2.0) => #f)
      ;; Affinity-Union budgeted (`U = 12` with kAcc = 2.0) strictly beats B=1!
      (check (moe-coupon-collector-beats-b1? 10.0 1.1 8 12 2.0) => #t)
      ;; B=1 direct fast fused path (`budget = 0`)
      (let-values (((ek bud akb) (moe-compute-affinity-union-akb 1 8 4 #t 0 #t)))
        (check ek => 4)
        (check bud => 0)
        (check akb => 4))
      ;; B=4 strict-exact-rho avoids unmodeled coalesce drops (`budget = 0`, 37.98 ms silicon optimal!)
      (let-values (((ek bud akb) (moe-compute-affinity-union-akb 4 8 4 #t 0 #t)))
        (check ek => 4)
        (check bud => 0)
        (check akb => 4))
      ;; B=8 enforces budget=12 (avoiding B=8, budget=8 AMX spill cliff!)
      (let-values (((ek bud akb) (moe-compute-affinity-union-akb 8 8 4 #t 0 #t)))
        (check ek => 4)
        (check bud => 12)
        (check akb => (+ 4 (* 12 256)))))

    (test-case "6. ADR-0243 Campaign 2A Multi-Cut Schedule & Softcap-Raw Monotonicity"
      (check (cegar-default-cut-layers 30) => '(24 26 28))
      (check (cegar-default-cut-layers 32) => '(24 28 30))
      ;; Raw vs softcap(30) contraction demonstration (Lean Theorem 6 & 8):
      (let* ((sc 30.0)
             (cap (lambda (z) (* sc (tanh (/ z sc)))))
             (z1 78.0) (z2 60.0)
             (raw-m (- z1 z2))
             (cap-m (- (cap z1) (cap z2))))
        ;; Softcap crushes raw margin 18.0 -> ~0.74 < 2.0, while raw clears threshold 3.0!
        (check (> raw-m 6.0) => #t)
        (check (< cap-m 2.0) => #t)
        (check (cegar-margin-certified? raw-m 2 0.75) => #t)
        (check (cegar-margin-certified? cap-m 2 0.75) => #f)))))
