;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature: Fail-Closed Dimensionless Budget Envelope & GDN/Post-Norm Hygiene
;;; (`runtime/dynamical-stability/features/budget-envelope/objects.ss`, `ADS-1` & `ADS-8`).
;;;
;;; Bound 1-to-1 with Lean 4 `AbliteratedDynamicalStabilityAndDampingSafety.lean`:
;;;   - `ADS-1a..1d`: Strict two-sided GDN spectral contraction band (`0 < rhoMin <= rho <= rhoMax < 1024`)
;;;                   and Post-Norm RMS variance floor (`epsFloor > 0`, `gammaSq <= cap * (s2 + epsFloor)`).
;;;   - `ADS-8`: Fail-closed admissible dynamic config lattice rejecting out-of-envelope mutations
;;;              atomically while preserving the last certified configuration.
;;;   - Declarative JSON-Prototype loading via `json-proto` (`../../specs/dynamical-stability-default.json`).

(import (only-in :clan/poo/object .def .o .@ object? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/profiles/config/dynamical-stability
                 dynamical-stability-desc?
                 dynamical-stability-desc-policy-id
                 dynamical-stability-desc-rho-min-q10
                 dynamical-stability-desc-rho-max-q10
                 dynamical-stability-desc-post-norm-eps-floor
                 dynamical-stability-desc-max-gain-sq-cap
                 dynamical-stability-desc-max-observer-pct
                 dynamical-stability-desc-loop-ratio-pct
                 dynamical-stability-desc-min-period-run
                 dynamical-stability-desc-rolling-tail-window
                 dynamical-stability-desc-max-escapes
                 dynamical-stability-desc-max-loop-periods
                 dynamical-stability-desc-max-total-steps
                 dynamical-stability-desc-d-base-healthy-floor)
        :tao3k/kontinuum/runtime/dynamical-stability/types)

(declare (block) (standard-bindings) (extended-bindings))

(export
  +ads-q10-scale+
  +ads-gdn-log-decay-floor-f32+
  DynamicStabilityBudgetContract
  DynamicStabilityBudgetDefaultJson
  DynamicStabilityBudget.
  proto->dynamic-stability-budget
  config-desc->dynamic-stability-budget
  admissible-dynamic-stability-budget?
  validate-dynamic-stability-budget!
  apply-dynamic-stability-budget
  gdn-energy-step
  gdn-two-sided-band-valid?
  gdn-rho-q10->log-decay-ceil
  postnorm-rms-gain-bounded?
  BudgetEnvelopeExports
  EnableBudgetEnvelope)

(def +ads-q10-scale+ 1024)
(def +ads-gdn-log-decay-floor-f32+ -87.0)

(def DynamicStabilityBudgetContract
  (ProtoRecord
    (list
      (list 'policy-id            ProtoSymbol  'dynamical-stability-default)
      (list 'rho-min-q10          ProtoInteger 64)
      (list 'rho-max-q10          ProtoInteger 992)
      (list 'post-norm-eps-floor  ProtoInteger 1)
      (list 'max-gain-sq-cap      ProtoInteger 64)
      (list 'max-observer-pct     ProtoInteger 2)
      (list 'loop-ratio-pct       ProtoInteger 45)
      (list 'min-period-run       ProtoInteger 2)
      (list 'rolling-tail-window  ProtoInteger 16)
      (list 'max-escapes          ProtoInteger 3)
      (list 'max-loop-periods     ProtoInteger 3)
      (list 'max-total-steps      ProtoInteger 4096)
      (list 'd-base-healthy-floor ProtoInteger 32))))

;; Bit-identical to Lean 4 `admissibleDynamicAdsConfig` (`ADS-8`) + complete dimensionless bounds.
(def (admissible-dynamic-stability-budget? b) => :boolean
  (and (dynamic-stability-budget? b)
       (using (b :- dynamic-stability-budget)
         (and (symbol? b.policy-id)
              (fx> b.rho-min-q10 0)
              (fx<= b.rho-min-q10 b.rho-max-q10)
              (fx< b.rho-max-q10 +ads-q10-scale+)
              (fx> b.post-norm-eps-floor 0)
              (fx> b.max-gain-sq-cap 0)
              (fx>= b.max-observer-pct 0)
              (fx< b.max-observer-pct 100)
              (fx> b.loop-ratio-pct 0)
              (fx< b.loop-ratio-pct 100)
              (fx> b.min-period-run 0)
              (fx> b.rolling-tail-window 0)
              (fx> b.max-escapes 0)
              (fx> b.max-loop-periods 0)
              (fx> b.max-total-steps 0)
              (fx> b.d-base-healthy-floor 0)))))

(def (validate-dynamic-stability-budget! b) => dynamic-stability-budget
  (unless (admissible-dynamic-stability-budget? b)
    (error "DynamicStabilityBudget.: inadmissible dynamic budget violates ADS-8 safety lattice"
           b))
  (:- b dynamic-stability-budget))

;; Convert any POO prototype conforming to `DynamicStabilityBudgetContract` into a validated
;; unboxed `dynamic-stability-budget` struct.
(def (proto->dynamic-stability-budget proto) => dynamic-stability-budget
  (make-dynamic-stability-budget
    (:- (.@ proto policy-id) :symbol)
    (:- (.@ proto rho-min-q10) :fixnum)
    (:- (.@ proto rho-max-q10) :fixnum)
    (:- (.@ proto post-norm-eps-floor) :fixnum)
    (:- (.@ proto max-gain-sq-cap) :fixnum)
    (:- (.@ proto max-observer-pct) :fixnum)
    (:- (.@ proto loop-ratio-pct) :fixnum)
    (:- (.@ proto min-period-run) :fixnum)
    (:- (.@ proto rolling-tail-window) :fixnum)
    (:- (.@ proto max-escapes) :fixnum)
    (:- (.@ proto max-loop-periods) :fixnum)
    (:- (.@ proto max-total-steps) :fixnum)
    (:- (.@ proto d-base-healthy-floor) :fixnum)))

;; Project a `Profiles.Config` `dynamical-stability-desc`, POO prototype, or existing
;; `dynamic-stability-budget` into an unboxed `dynamic-stability-budget` (without crashing
;; on malformed candidate structs so `apply-dynamic-stability-budget` can reject fail-closed).
(def (config-desc->dynamic-stability-budget src)
  (cond
    ((dynamic-stability-budget? src) src)
    ((dynamical-stability-desc? src)
     (make-dynamic-stability-budget
       (dynamical-stability-desc-policy-id src)
       (dynamical-stability-desc-rho-min-q10 src)
       (dynamical-stability-desc-rho-max-q10 src)
       (dynamical-stability-desc-post-norm-eps-floor src)
       (dynamical-stability-desc-max-gain-sq-cap src)
       (dynamical-stability-desc-max-observer-pct src)
       (dynamical-stability-desc-loop-ratio-pct src)
       (dynamical-stability-desc-min-period-run src)
       (dynamical-stability-desc-rolling-tail-window src)
       (dynamical-stability-desc-max-escapes src)
       (dynamical-stability-desc-max-loop-periods src)
       (dynamical-stability-desc-max-total-steps src)
       (dynamical-stability-desc-d-base-healthy-floor src)))
    ((object? src) (proto->dynamic-stability-budget src))
    (else #f)))

;; Fail-closed atomic config swap (`ADS-8`): preserves `current-budget` unchanged whenever
;; `proposed-budget` violates any safety inequality.
(def (apply-dynamic-stability-budget
       (current-budget : dynamic-stability-budget)
       proposed-budget)
  (if (admissible-dynamic-stability-budget? proposed-budget)
    (values (:- proposed-budget dynamic-stability-budget) #t)
    (values current-budget #f)))

;; Bit-identical to Lean 4 `gdnEnergyStep` (`ADS-1a`, `ADS-1b`, `RED-NEG-ADS-1`, `RED-NEG-ADS-13`).
(def (gdn-energy-step (rho-q10 : :fixnum) (steps : :fixnum) (e0 : :fixnum)) => :fixnum
  (let lp ((k (fxmax 0 steps)) (e (fxmax 0 e0)))
    (if (fx<= k 0)
      e
      (lp (fx- k 1) (:- (quotient (* e rho-q10) +ads-q10-scale+) :fixnum)))))

;; Bit-identical to Lean 4 `ADS-1d` two-sided contraction band predicate.
(def (gdn-two-sided-band-valid? (b : dynamic-stability-budget) (rho-q10 : :fixnum)) => :boolean
  (and (fx> b.rho-min-q10 0)
       (fx<= b.rho-min-q10 rho-q10)
       (fx<= rho-q10 b.rho-max-q10)
       (fx< b.rho-max-q10 +ads-q10-scale+)))

;; Pure-Scheme range-reduced `ln(r)` for `r in (0, 1)` (ZERO `-lm` C linker dependency).
(def (%fl-ln-unit (r : :flonum)) => :flonum
  (let red ((x r) (k 0))
    (if (fl< x 0.5)
      (red (fl* x 2.0) (fx+ k 1))
      (let* ((u  (fl/ (fl- 1.0 x) (fl+ 1.0 x)))
             (u2 (fl* u u)))
        (let lp ((term u) (n 1) (acc 0.0))
          (if (fx> n 31)
            (fl- (fl* -2.0 acc) (fl* (exact->inexact k) 0.6931471805599453))
            (lp (fl* term u2) (fx+ n 2) (fl+ acc (fl/ term (exact->inexact n))))))))))

;; Computes strict negative IEEE-754 log-decay upper ceiling (`< 0.0`) from `rho-max-q10 < 1024`.
(def (gdn-rho-q10->log-decay-ceil (rho-max-q10 : :fixnum)) => :flonum
  (unless (and (fx> rho-max-q10 0) (fx< rho-max-q10 +ads-q10-scale+))
    (error "gdn-rho-q10->log-decay-ceil: rho-max-q10 must lie strictly in (0, 1024)"
           rho-max-q10))
  (let ((lg (%fl-ln-unit (fl/ (exact->inexact rho-max-q10) (exact->inexact +ads-q10-scale+)))))
    (flmax +ads-gdn-log-decay-floor-f32+ (flmin -1.0e-6 lg))))

;; Bit-identical to Lean 4 `ADS-1c` Post-Norm variance-floor orthogonal gain bound:
;;   `gamma-sq <= max-gain-sq-cap * (s2 + post-norm-eps-floor)`.
(def (postnorm-rms-gain-bounded?
       (b : dynamic-stability-budget)
       (gamma-sq : :fixnum)
       (s2 : :fixnum)) => :boolean
  (and (fx> b.post-norm-eps-floor 0)
       (<= gamma-sq (* b.max-gain-sq-cap (+ (fxmax 0 s2) b.post-norm-eps-floor)))))

(def DynamicStabilityBudgetDefaultJson
  (let ((p (json-proto DynamicStabilityBudgetContract
                       "../../specs/dynamical-stability-default.json")))
    (force-object p)
    (validate-dynamic-stability-budget! (proto->dynamic-stability-budget p))
    p))

(.def (DynamicStabilityBudget. self [DynamicStabilityBudgetDefaultJson])
  feature-name:                'dynamical-stability-budget-envelope
  implementation-name:         'fail-closed-dimensionless-ads8-budget-lattice
  to-struct:                   (lambda () (proto->dynamic-stability-budget self))
  admissible?:                 admissible-dynamic-stability-budget?
  validate!:                   validate-dynamic-stability-budget!
  apply-budget:                apply-dynamic-stability-budget
  gdn-energy-step:             gdn-energy-step
  gdn-two-sided-band-valid?:   gdn-two-sided-band-valid?
  gdn-rho-q10->log-decay-ceil: gdn-rho-q10->log-decay-ceil
  postnorm-rms-gain-bounded?:  postnorm-rms-gain-bounded?)

(def BudgetEnvelopeExports
  (.o (feature := 'dynamical-stability-budget-envelope)
      (implementation := 'fail-closed-dimensionless-ads8-budget-lattice)
      (library := 'tao3k/kontinuum/runtime/dynamical-stability/features/budget-envelope/interface)
      (budget-prototype := DynamicStabilityBudget.)
      (proto->budget := proto->dynamic-stability-budget)
      (admissible? := admissible-dynamic-stability-budget?)
      (validate! := validate-dynamic-stability-budget!)
      (apply-budget := apply-dynamic-stability-budget)
      (gdn-energy-step := gdn-energy-step)
      (gdn-two-sided-band-valid? := gdn-two-sided-band-valid?)
      (gdn-rho-q10->log-decay-ceil := gdn-rho-q10->log-decay-ceil)
      (postnorm-rms-gain-bounded? := postnorm-rms-gain-bounded?)))

(def (EnableBudgetEnvelope (inherited :~ object?))
  (.o (:: self inherited)
      (budget-envelope := BudgetEnvelopeExports)))
