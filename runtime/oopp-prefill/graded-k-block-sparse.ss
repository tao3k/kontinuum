;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Semantic POO Policy for Continuous Convergence-Modulated
;;; Graded-K Expert Budgeting (`REQ-EMMU-78`) and Same-Layer Exact Activation-
;;; Energy Block-Sparse Down-Projection (`REQ-EMMU-79`,
;;; `runtime/oopp-prefill/graded-k-block-sparse.ss`).
;;;
;;; Strictly platform-agnostic & zero closed-cardinality naming:
;;;   - Completely decoupled from low-level native bindings and serving layers.
;;;   - Open parameterized POO prototype slots.

(import :clan/poo/object)

(export GradedKBudgetPolicy.
        BlockSparseDownProjPolicy.
        plan-graded-k-block-sparse)

(.def GradedKBudgetPolicy.
  max-ceil-bps: 9500
  min-warmup-layers: 1
  .cfg-valid?:
    (lambda (pol top-k conv-tau-bps ceil-bps floor-k audit-exact?)
      (and (>= top-k 1)
           (>= (.@ pol min-warmup-layers) 1)
           (or (not audit-exact?) (and (= ceil-bps 0) (= floor-k 0)))
           (or (= ceil-bps 0) (= floor-k 0)
               (and (>= floor-k 1)
                    (< floor-k top-k)
                    (> ceil-bps conv-tau-bps)
                    (<= ceil-bps (.@ pol max-ceil-bps))))))
  .select-k:
    (lambda (pol is-spine? audit-exact? layer-idx rho-bps prev-streak max-streak
                 conv-tau-bps ceil-bps floor-k top-k)
      (cond
        ((<= top-k 0) 0)
        ((or audit-exact? is-spine? (< layer-idx (.@ pol min-warmup-layers))) top-k)
        ((and (> conv-tau-bps 0) (< rho-bps conv-tau-bps) (< prev-streak max-streak)) 0)
        ((or (= ceil-bps 0) (= floor-k 0) (>= floor-k top-k)
             (<= ceil-bps conv-tau-bps) (> ceil-bps (.@ pol max-ceil-bps))) top-k)
        ((>= rho-bps ceil-bps) top-k)
        (else
         (let* ((num (if (> rho-bps conv-tau-bps) (- rho-bps conv-tau-bps) 0))
                (den (- ceil-bps conv-tau-bps))
                (span (- top-k floor-k))
                (k-raw (+ floor-k (quotient (* num span) den))))
           (min top-k (max floor-k k-raw)))))))

(.def BlockSparseDownProjPolicy.
  max-blocks: 16
  min-mass-bps: 5000
  full-mass-bps: 10000
  .cfg-valid?:
    (lambda (pol n-blocks mass-bps min-active audit-exact?)
      (and (>= n-blocks 1)
           (<= n-blocks (.@ pol max-blocks))
           (or (not audit-exact?) (or (= mass-bps 0) (= mass-bps (.@ pol full-mass-bps))))
           (or (= mass-bps 0) (= mass-bps (.@ pol full-mass-bps))
               (and (>= mass-bps (.@ pol min-mass-bps))
                    (<= mass-bps (.@ pol full-mass-bps))
                    (>= min-active 1)
                    (<= min-active n-blocks)))))
  .telemetry-bytes:
    (lambda (pol max-groups)
      (* max-groups (+ (.@ pol max-blocks) 1) 4)))

(def (plan-graded-k-block-sparse (top-k : :fixnum)
                                 (ffn-blocks : :fixnum)
                                 (conv-tau-bps : :fixnum)
                                 (ceil-bps-in : :fixnum)
                                 (floor-k-in : :fixnum)
                                 (mass-bps-in : :fixnum)
                                 (min-active-in : :fixnum)
                                 (max-groups : :fixnum)
                                 (audit-exact? : :boolean)
                                 (gk-pol GradedKBudgetPolicy.)
                                 (bs-pol BlockSparseDownProjPolicy.))
  (let* ((eff-ceil (if audit-exact? 0 ceil-bps-in))
         (eff-floor (if audit-exact? 0 floor-k-in))
         (eff-mass (if audit-exact? (.@ bs-pol full-mass-bps) mass-bps-in))
         (eff-min-act (if (<= min-active-in 0) 1 min-active-in))
         (gk-ok? (.call GradedKBudgetPolicy. .cfg-valid?
                        gk-pol top-k conv-tau-bps eff-ceil eff-floor audit-exact?))
         (bs-ok? (.call BlockSparseDownProjPolicy. .cfg-valid?
                        bs-pol ffn-blocks eff-mass eff-min-act audit-exact?)))
    (unless (and gk-ok? bs-ok?)
      (error "plan-graded-k-block-sparse: contract violation"))
    (.o graded-k-enabled?: (and (> eff-ceil 0) (> eff-floor 0))
        effective-graded-ceil-bps: eff-ceil
        effective-graded-floor: eff-floor
        block-sparse-dn-enabled?: (and (> eff-mass 0) (< eff-mass (.@ bs-pol full-mass-bps)))
        effective-energy-mass-bps: eff-mass
        effective-min-active-blocks: eff-min-act
        spine-always-dense?: #t
        telemetry-bytes: (.call BlockSparseDownProjPolicy. .telemetry-bytes bs-pol max-groups))))
