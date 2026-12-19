;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Red-Team Witness Suite for Wave D18A Per-Layer Selective `strict_fs`
;;; Exact `0-ULP` Fallback Gate, Zero-Waste Budget Recycling, and Single-CB GPU
;;; Top-M Sentinel Contract (`PerLayerStrictFallbackSafety.lean`,
;;; Theorems 1-6 & `[RED-NEG 116..120]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/selective-fallback-gate
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/objects)

(export selective-fallback-gate-pbt-test)

(def (make-uniform-probs n)
  (make-f64vector n (fl/ 1.0 (exact->inexact n))))

(def (make-sharp-probs n sharp-mass)
  (let* ((v (make-f64vector n 0.0))
         (rem-mass (flmax 0.0 (fl- 1.0 sharp-mass)))
         (rest-cnt (fxmax 1 (fx- n 2)))
         (each     (fl/ rem-mass (exact->inexact rest-cnt))))
    (do ((b 0 (fx+ b 1))) ((fx>= b n))
      (f64vector-set! v b each))
    (f64vector-set! v 0 (fl* 0.5 sharp-mass))
    (f64vector-set! v (fx- n 1) (fl* 0.5 sharp-mass))
    v))

(def selective-fallback-gate-pbt-test
  (test-suite "Wave D18A: Per-Layer Selective strict_fs Fallback & Budget Recycling"

    (test-case "[RED-NEG 116] Selective per-layer fallback isolates diffuse Layer 0 without collapsing sharp Layers 1..4"
      ;; 5-layer Gemma-4 topology at 8K (`n0 = 256` blocks/layer = 1280 total):
      ;; Layer 0 is diffuse uniform (ret at M=16 is 16/256 = 0.0625 -> L1 = 1.875 > tau=0.60)
      ;; Layers 1..4 are sharp (ret >= 0.85 -> L1 <= 0.30 <= tau=0.60)
      (let* ((l0 (make-uniform-probs 256))
             (l1 (make-sharp-probs 256 0.85))
             (l2 (make-sharp-probs 256 0.85))
             (l3 (make-sharp-probs 256 0.85))
             (l4 (make-sharp-probs 256 0.85))
             (plan (ics-plan-selective-fallback-with-recycling
                     (list l0 l1 l2 l3 l4) 80
                     tau-l1: 0.60 m-min: 4 scores-are-probs?: #t
                     recycle-budget?: #t)))
        (check (ics-selective-fallback-plan-admitted? plan) => #t)
        (check (ics-selective-fallback-plan-fallback-layer-count plan) => 1)
        (check (ics-selective-fallback-plan-sparse-layer-count plan) => 4)
        (check (car (ics-selective-fallback-plan-layer-modes plan)) => +ics-layer-mode-exact-zero-ulp+)
        (check (andmap (lambda (m) (eq? m +ics-layer-mode-sparse-top-m+))
                       (cdr (ics-selective-fallback-plan-layer-modes plan))) => #t)
        ;; Every single layer satisfies effective-l1 <= tau (0.0 on fallback Layer 0)!
        (check (car (ics-selective-fallback-plan-layer-effective-l1 plan)) => 0.0)
        (check (andmap (lambda (e) (fl<= e 0.6000001))
                       (ics-selective-fallback-plan-layer-effective-l1 plan)) => #t)
        ;; GPU sentinels: Layer 0 = 0 (exact 0-ULP), Layers 1..4 > 0 (sparse Top-M_l)!
        (check (car (ics-selective-fallback-plan-gpu-kept-sentinels plan)) => 0)
        (check (andmap (lambda (s) (and (fx>= s 4) (fx<= s 256)))
                       (cdr (ics-selective-fallback-plan-gpu-kept-sentinels plan))) => #t)
        ;; Effective blocks read = 256 + 80 = 336 vs 1280 whole-model fallback (~3.81x KV reduction!)
        (check (ics-selective-fallback-plan-effective-blocks-read plan) => 336)
        (check (fl> (ics-selective-fallback-plan-kv-read-reduction plan) 3.5) => #t)))

    (test-case "[RED-NEG 117] Zero-Waste Budget Recycling prevents cascading fallback on remaining sparse layers"
      ;; 3 layers (n0=16 each), total-budget=12 (4/layer initially), tau=0.60 (need ret >= 0.70):
      ;; Layer 0: completely uniform (16 blocks, 4/16 = 0.25 -> L1=1.50 > 0.60 -> MUST fallback!).
      ;; Layers 1 & 2: 6 active blocks holding 0.14 each (total 0.84; 4 blocks hold 0.56 -> L1=0.88 > 0.60,
      ;;   but 6 blocks hold 0.84 -> L1=0.32 <= 0.60!).
      ;;   - WITHOUT recycling (`recycle-budget?: #f`), Layers 1 & 2 stay at M=4 and ALSO fallback (3/3 fallback!).
      ;;   - WITH recycling (`recycle-budget?: #t`), Layer 0 frees 4 slots -> Layers 1 & 2 grow to (6, 6)
      ;;     and BOTH STAY SPARSE (only 1/3 fallback)!
      (let* ((l0 (make-uniform-probs 16))
             (mk-mid (lambda ()
                       (let ((v (make-f64vector 16 0.016)))
                         (f64vector-set! v 0 0.14)
                         (f64vector-set! v 15 0.14)
                         (f64vector-set! v 2 0.14)
                         (f64vector-set! v 3 0.14)
                         (f64vector-set! v 4 0.14)
                         (f64vector-set! v 5 0.14)
                         v)))
             (l1 (mk-mid))
             (l2 (mk-mid))
             (plan-rec   (ics-plan-selective-fallback-with-recycling
                           (list l0 l1 l2) 12 tau-l1: 0.50 m-min: 2
                           scores-are-probs?: #t recycle-budget?: #t))
             (plan-norec (ics-plan-selective-fallback-with-recycling
                           (list l0 l1 l2) 12 tau-l1: 0.50 m-min: 2
                           scores-are-probs?: #t recycle-budget?: #f)))
        (check (ics-selective-fallback-plan-fallback-layer-count plan-rec) => 1)
        (check (ics-selective-fallback-plan-sparse-layer-count plan-rec) => 2)
        (check (ics-selective-fallback-plan-layer-budgets plan-rec) => '(16 6 6))
        ;; Without recycling, a borderline sibling cascades into fallback too (`2 > 1`)!
        (check (fx> (ics-selective-fallback-plan-fallback-layer-count plan-norec)
                    (ics-selective-fallback-plan-fallback-layer-count plan-rec)) => #t)
        (check (fx< (ics-selective-fallback-plan-effective-blocks-read plan-rec)
                    (ics-selective-fallback-plan-effective-blocks-read plan-norec)) => #t)))

    (test-case "[RED-NEG 118] Bounded termination in <= L rounds & universal L1 <= tau across randomized PBT"
      (do ((trial 1 (fx+ trial 1))) ((fx> trial 25))
        (let* ((nl (fx+ 2 (fxmodulo trial 7)))
               (n0 (fx+ 8 (fxmodulo (fx* trial 5) 25)))
               (tau (fl+ 0.25 (fl* 0.15 (exact->inexact (fxmodulo trial 5)))))
               (svs (let loop ((l 0) (acc '()))
                      (if (fx>= l nl)
                        (reverse acc)
                        (let ((v (make-f64vector n0 0.0))
                              (z 0.0))
                          (do ((b 0 (fx+ b 1))) ((fx>= b n0))
                            (let ((w (if (fx= (fxmodulo (fx+ l trial) 3) 0)
                                       1.0
                                       (flexp (fl* -0.6 (exact->inexact b))))))
                              (f64vector-set! v b w)
                              (set! z (fl+ z w))))
                          (do ((b 0 (fx+ b 1))) ((fx>= b n0))
                            (f64vector-set! v b (fl/ (f64vector-ref v b) z)))
                          (loop (fx+ l 1) (cons v acc))))))
               (tot-bgt (fx* nl (fxmin 4 n0)))
               (plan (ics-plan-selective-fallback-with-recycling
                       svs tot-bgt tau-l1: tau m-min: 2 scores-are-probs?: #t)))
          (check (ics-selective-fallback-plan-admitted? plan) => #t)
          (check (fx<= (ics-selective-fallback-plan-rounds-used plan) (fx+ nl 1)) => #t)
          (check (andmap (lambda (e) (fl<= e (fl+ tau 1e-9)))
                         (ics-selective-fallback-plan-layer-effective-l1 plan)) => #t)
          (check (andmap (lambda (s) (and (fx>= s 0) (fx<= s n0)))
                         (ics-selective-fallback-plan-gpu-kept-sentinels plan)) => #t))))

    (test-case "[RED-NEG 119 & 120] Fail-closed strict-track GPU sentinel = 0 & POO surface"
      (check (ics-gpu-topm-sentinel-kept-cnt
               +ics-routing-flat-strict-zero-ulp+ +ics-layer-mode-sparse-top-m+ 8 34) => 0)
      (check (ics-gpu-topm-sentinel-kept-cnt
               +ics-routing-star-causal-routed-top-m+ +ics-layer-mode-exact-zero-ulp+ 8 34) => 0)
      (check (ics-gpu-topm-sentinel-kept-cnt
               +ics-routing-star-causal-routed-top-m+ +ics-layer-mode-sparse-top-m+ 64 34) => 0)
      (check (ics-gpu-topm-sentinel-kept-cnt
               +ics-routing-star-causal-routed-top-m+ +ics-layer-mode-sparse-top-m+ 8 34) => 8)
      (let* ((l0 (make-sharp-probs 32 0.9))
             (strict-plan (ics-plan-selective-fallback-with-recycling
                            (list l0 l0) 8
                            routing-track: +ics-routing-flat-strict-zero-ulp+)))
        (check (ics-selective-fallback-plan-gpu-kept-sentinels strict-plan) => '(0 0))
        (check (ics-selective-fallback-plan-fallback-layer-count strict-plan) => 2)
        (check (ics-selective-fallback-plan-layer-effective-l1 strict-plan) => '(0.0 0.0)))
      (check (procedure? (.@ PyramidalSuperBlockIndex. gpu-topm-sentinel-kept-cnt)) => #t)
      (check (procedure? (.@ PyramidalSuperBlockIndex. plan-selective-fallback)) => #t)
      (check (procedure? (.@ PyramidalSuperBlockIndex. eval-selective-fallback)) => #t))))
