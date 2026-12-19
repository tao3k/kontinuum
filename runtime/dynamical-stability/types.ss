;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Unboxed Types & Sealed POO Scope Contracts for `Runtime.DynamicalStability`
;;; (`ADS-1..ADS-9` — Abliterated / Hybrid-GDN Dynamical Stability Governance).
;;;
;;; Strictly self-contained under `runtime/dynamical-stability/` (`ADS-9`):
;;;   - ZERO `std/` domain leakage
;;;   - ZERO hardcoded model/chip/magic thresholds (all dimensionless budgets via `ADS-8`)
;;;   - ZERO C/FFI imports, ZERO raw OS mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Object)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(declare (block) (standard-bindings) (extended-bindings))

(export
  (struct-out dynamic-stability-budget)
  (struct-out stability-step-evidence)
  (struct-out stability-governor-state)
  (struct-out stability-wave-receipt)
  (struct-out partial-wave-commit-plan)
  DynamicStabilityBudgetType
  StabilityStepEvidenceType
  StabilityGovernorStateType
  StabilityWaveReceiptType
  PartialWaveCommitPlanType
  DynamicalStabilityPrototypesType
  DynamicalStabilityScopeType)

;; Dimensionless dynamic stability budget (`ADS-1`, `ADS-2`, `ADS-3`, `ADS-4`, `ADS-5`, `ADS-8`).
;; Scale for spectral ratios & novelty factors: `Q10 = 1024`.
(defstruct dynamic-stability-budget
  ((policy-id             : :symbol)
   (rho-min-q10           : :fixnum)  ;; strict lower GDN contraction floor (> 0, <= rho-max-q10)
   (rho-max-q10           : :fixnum)  ;; strict upper GDN contraction ceiling (< 1024)
   (post-norm-eps-floor   : :fixnum)  ;; strictly positive Post-Norm variance floor (> 0)
   (max-gain-sq-cap       : :fixnum)  ;; upper bound on squared orthogonal gain amplification
   (max-observer-pct      : :fixnum)  ;; max single-pass observer DRAM overhead (% of wAct, < 100)
   (loop-ratio-pct        : :fixnum)  ;; relative centered Hamming drop ratio (1..99)
   (min-period-run        : :fixnum)  ;; minimum contiguous periodic blocks before Zone-1 decay (> 0)
   (rolling-tail-window   : :fixnum)  ;; O(W_rec) rolling tail comparison window (> 0)
   (max-escapes           : :fixnum)  ;; finite well-founded escape budget per turn (> 0)
   (max-loop-periods      : :fixnum)  ;; Tier-B structure-independent hard period breaker (> 0)
   (max-total-steps       : :fixnum)  ;; monotone total generation step ceiling (> 0)
   (d-base-healthy-floor  : :fixnum)) ;; healthy-only EMA calibration floor (> 0, ADS-2c)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#dynamic-stability-budget)

;; Single-wave admission predicates observed in single pass (`extraForwardWaves == 0`, `ADS-2/4/5`).
(defstruct stability-step-evidence
  ((legal-close?            : :boolean)
   (eos-hazard-active?      : :boolean)
   (innovation-exhausted?   : :boolean)
   (centered-recurrence?    : :boolean)
   (ast-cursor-advanced?    : :boolean)
   (sustained-loop-periods  : :fixnum)
   (recurrence-origin       : :fixnum)
   (has-matching-gdn-snap?  : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#stability-step-evidence)

;; Runtime governor state preserving causal egress, dual KV+GDN epoch, and zero kernel forks (`ADS-4`).
(defstruct stability-governor-state
  ((cursor-pos         : :fixnum)
   (committed-egress   : :fixnum)
   (kv-epoch           : :fixnum)
   (gdn-epoch          : :fixnum)
   (escapes-used       : :fixnum)
   (total-steps        : :fixnum)
   (stopped?           : :boolean)
   (head-kernel-forks  : :fixnum)
   (d-base-ema         : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#stability-governor-state)

;; Partial-wave causal truncation plan for `B > 1` speculative verification (`ADS-7b`).
(defstruct partial-wave-commit-plan
  ((valid?            : :boolean)
   (committed-tokens  : :fixnum)
   (new-cursor-pos    : :fixnum)
   (new-kv-epoch      : :fixnum)
   (new-gdn-epoch     : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#partial-wave-commit-plan)

;; Audited wave decision receipt emitted by `DynamicalStabilityWavefrontBridge.`.
(defstruct stability-wave-receipt
  ((regime               : :symbol)   ;; 'healthy-zero-ulp-continue | 'rollback-excise-and-ban |
                                      ;; 'forward-span-mask-and-ban | 'clean-stop-graceful |
                                      ;; 'clean-stop-with-closure
   (rollback-t0          : :fixnum)   ;; -1 when not rolling back
   (closure-trailer      : :string)   ;; "" unless Tier-B fired with open delimiters (`ADS-5b`)
   (admitted-draft-len   : :fixnum)   ;; 0 when periodic draft vetoed (`ADS-7a`)
   (extra-forward-waves  : :fixnum)   ;; invariant: 0 (`ADS-2a`)
   (cpu-layer-syncs      : :fixnum)   ;; invariant: 0 (`ADS-2a`)
   (head-kernel-forks    : :fixnum)   ;; invariant: 0 (`ADS-4`)
   (termination-measure  : :fixnum)   ;; strictly decreasing on active steps (`ADS-4b`)
   (invariant-ok?        : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#stability-wave-receipt)

(define-type (DynamicStabilityBudgetType @ Type.)
  .element?: dynamic-stability-budget?)

(define-type (StabilityStepEvidenceType @ Type.)
  .element?: stability-step-evidence?)

(define-type (StabilityGovernorStateType @ Type.)
  .element?: stability-governor-state?)

(define-type (StabilityWaveReceiptType @ Type.)
  .element?: stability-wave-receipt?)

(define-type (PartialWaveCommitPlanType @ Type.)
  .element?: partial-wave-commit-plan?)

(define-type DynamicalStabilityPrototypesType
  (.cc (Record budget:           [Object]
               phase-governor:   [Object]
               speculative-veto: [Object]
               novelty-conservation: [Object]
               scoped-endorser:  [Object]
               wavefront-bridge: [Object]
               cjk-stability:    [Object]
               module:           [Object])
       identity: 'runtime/dynamical-stability-prototypes
       sealed: #t))

(define-type DynamicalStabilityScopeType
  (.cc (Record admissible-budget?:     [ProcedureType]
               apply-budget:           [ProcedureType]
               classify-regime:        [ProcedureType]
               step-governor:          [ProcedureType]
               termination-measure:    [ProcedureType]
               closure-trailer:        [ProcedureType]
               admitted-draft-len:     [ProcedureType]
               stratum-novelty-q10:    [ProcedureType]
               scoped-epistemic-admit?: [ProcedureType]
               enable-dynamical-stability: [ProcedureType]
               prototypes:             [DynamicalStabilityPrototypesType])
       identity: 'runtime/dynamical-stability-scope
       sealed: #t))
