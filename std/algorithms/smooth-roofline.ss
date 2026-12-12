;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generic Smooth Williams-Waterman-Patterson Roofline & Little's Law
;;; Occupancy Pareto Optimizer (`std/algorithms/smooth-roofline.ss`).
;;;
;;; Formal Feature Name:        'smooth-roofline-optimizer
;;; Formal Implementation Name: 'williams-waterman-patterson-smooth-roofline-pareto-solver
;;;
;;; Inherited via POO by `kernel/tile-schedule/tile-dispatch-solver.ss`
;;; (`UnifiedTileEngine.`) and reusable across any operator or accelerator.

(import (only-in :clan/poo/object .def .o .@ .call)
        "../contracts/objects.ss")

(export
  smooth-roofline-step-us
  little-law-sram-occupancy
  occupancy-effective-bw-scale
  select-pareto-min-cost
  clamp-vsync-slice-us
  vsync-microquantum-admissible?
  vsync-tree-width-clamp
  l3-dispatch-no-allocate?
  SmoothRooflineOptimizer.)

;; Smooth Roofline execution time (microseconds) with partial memory/compute
;; latency hiding:
;;   t_step = max(t_mem, t_comp) + (1 - overlap) * min(t_mem, t_comp) + stage_us
;; Strictly breaks compute-bound ties in favor of single-pass weight reuse
;; (`overlap = 1.0` recovers classic flat Williams-Waterman-Patterson max).
(def (smooth-roofline-step-us bytes flops peak-bw-gbps peak-tflops
                              overlap-frac stage-overhead-us)
  (let* ((t-mem  (/ (exact->inexact bytes)
                    (* (max 1.0 (exact->inexact peak-bw-gbps)) 1000.0)))
         (t-comp (/ (exact->inexact flops)
                    (* (max 0.05 (exact->inexact peak-tflops)) 1000000.0)))
         (ov     (max 0.0 (min 1.0 (exact->inexact overlap-frac))))
         (hi     (max t-mem t-comp))
         (lo     (min t-mem t-comp)))
    (+ hi (* (- 1.0 ov) lo) (exact->inexact stage-overhead-us))))

;; Little's Law threadgroup occupancy per compute core from per-TG SRAM budget.
(def (little-law-sram-occupancy core-sram-bytes sram-bytes max-tgs-per-core)
  (if (<= sram-bytes 0)
    max-tgs-per-core
    (min max-tgs-per-core (quotient (max 1 core-sram-bytes) sram-bytes))))

;; Effective DRAM bandwidth utilization factor when active threadgroups/core
;; fall below the memory-latency hiding threshold `min-tgs-per-core`.
(def (occupancy-effective-bw-scale tgs-per-core min-tgs-per-core)
  (if (>= tgs-per-core (max 1 min-tgs-per-core))
    1.0
    (max 0.25 (/ (exact->inexact tgs-per-core)
                 (exact->inexact (max 1 min-tgs-per-core))))))

;; Generic feasibility-filtered minimum-cost Pareto selector.
;; `cost-fn` returns `#f` for infeasible candidates or a real cost `>= 0`.
;; Returns `(values best-candidate best-cost)` or `(values #f +inf.0)`.
(def (select-pareto-min-cost candidates cost-fn)
  (let lp ((cs candidates) (best #f) (best-cost +inf.0))
    (if (null? cs)
      (values best best-cost)
      (let* ((cand (car cs))
             (c    (cost-fn cand)))
        (if (and c (< c best-cost))
          (lp (cdr cs) cand c)
          (lp (cdr cs) best best-cost))))))

;; Post-Bandwidth Two-Sided VSync Pareto Micro-Quantum Clamp (`[800, 1500] us`).
;; Guarantees `<= 10%` fixed dispatch overhead (`80 us / 800 us`) and
;; `>= 5333 us` host UI margin (`8333 - 2 * 1500`) inside 120Hz VSync frames.
(def (clamp-vsync-slice-us (req-us : :fixnum)) => :fixnum
  (fxmax 800 (fxmin 1500 req-us)))

(def (vsync-microquantum-admissible? (slice-us : :fixnum)
                                     (in-flight : :fixnum)
                                     (fixed-ovh-us 80)
                                     (max-ovh-pct 10)
                                     (vsync-frame-us 8333)
                                     (ui-margin-us 5333)) => :boolean
  (and (fx>= slice-us 800)
       (fx<= slice-us 1500)
       (fx>= in-flight 1)
       (fx<= in-flight 2)
       (fx<= (fx* 100 fixed-ovh-us) (fx* max-ovh-pct slice-us))
       (fx<= (fx+ (fx* in-flight slice-us) ui-margin-us) vsync-frame-us)))

;; Dual-constraint VSync speculative tree-width clamp (`W <= 16`, `slice <= 1500 us`).
(def (vsync-tree-width-clamp (requested-w : :fixnum)
                             (per-branch-us : :fixnum)) => :fixnum
  (let* ((w-cap (fxmax 1 (fxmin 16 requested-w)))
         (by-us (if (fx<= per-branch-us 0)
                  w-cap
                  (fxmax 1 (fxquotient 1500 per-branch-us)))))
    (fxmin w-cap by-us)))

;; Mandatory streaming `No-Allocate` SLC bypass on L3 DRAM weight dispatches.
(def (l3-dispatch-no-allocate? (dram-weight-bytes : :fixnum)) => :boolean
  (fx> dram-weight-bytes 0))

(.def (SmoothRooflineOptimizer. self [SpinlockMemoizedMixin.])
  feature-name: 'smooth-roofline-optimizer
  implementation-name: 'williams-waterman-patterson-smooth-roofline-pareto-solver
  zero-ulp-exact?: #t
  step-us: (lambda (bytes flops bw-gbps tflops overlap-frac stage-us)
             (smooth-roofline-step-us bytes flops bw-gbps tflops overlap-frac stage-us))
  occupancy: (lambda (core-sram sram-bytes max-tgs)
               (little-law-sram-occupancy core-sram sram-bytes max-tgs))
  bw-scale: (lambda (tgs min-tgs)
              (occupancy-effective-bw-scale tgs min-tgs))
  select-pareto: (lambda (candidates cost-fn)
                   (select-pareto-min-cost candidates cost-fn))
  clamp-vsync-slice: clamp-vsync-slice-us
  vsync-admissible?: vsync-microquantum-admissible?
  clamp-tree-width: vsync-tree-width-clamp
  no-allocate-bypass?: l3-dispatch-no-allocate?)
