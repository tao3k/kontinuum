;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Calibrated Exact-Margin Pruner Surprisal Parity, Full-Pyramid Zero-Miss
;;; Resident DFlash Equivalence, Uncontaminated `tau(16)` Calibration, Unbiased
;;; `B = 16` Horizon Probe, and Resident Coalesced `tau(16)` Priors (`ZPR-1..ZPR-3`).
;;; Bound 1-to-1 with `ZeroPingPongCalibratedPrunerAndResidentDflashLaw.lean` and CBMC C11.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./tri-tier-pyramid-policy.ss")

(export
  CalibratedPrunerAndResidentDflashPolicy.
  zpr-pruner-calibrated-entropy-mbits
  zpr-pruner-calibrated-entropy-bits
  zpr-zero-miss-resident-dflash-regime?
  zpr-tau16-obs-valid?
  zpr-wide-horizon-probe-admissible?
  zpr-resident-coal-init-tau16-milli)

(.def (CalibratedPrunerAndResidentDflashPolicy. self [TriTierZeroMissPyramidPolicy.])
  feature-name:                   'wavefront-calibrated-pruner-and-resident-dflash
  implementation-name:            'zero-pingpong-pruner-surprisal-and-resident-dflash-horizon
  calibrated-pruner-surprisal?:   #t
  resident-full-pyramid-dflash?:  #t
  uncontaminated-tau16-obs?:      #t
  unbiased-b16-probe-enabled?:    #t)

(force-object CalibratedPrunerAndResidentDflashPolicy.)

;; ZPR-1: Integer-exact fail-closed calibrated surprisal upper envelope (milli-bits)
;; from exact 0-ULP top-1/top-2 logit margin (`margin-milli` in milli-nats):
;;   - invalid or `< 0`  -> `16000` mbits (instant `ZeroUlpExactCert.`)
;;   - exact tie (`0`)   -> `4500 > 3500` mbits (instant `ZeroUlpExactCert.`)
;;   - `m >= 6000`       -> `0` mbits
;;   - `0 <= m < 6000`   -> `4500000 / (1000 + 3*m + (m*m)/250)` (`<= 562` for all `m >= 1000`).
(def (zpr-pruner-calibrated-entropy-mbits (valid? : :boolean) (margin-milli : :fixnum)) => :fixnum
  (cond
    ((or (not valid?) (fx< margin-milli 0)) 16000)
    ((fx>= margin-milli 6000) 0)
    (else
     (let* ((m     margin-milli)
            (denom (+ 1000 (* 3 m) (quotient (* m m) 250))))
       (:- (quotient 4500000 denom) :fixnum)))))

(def (zpr-pruner-calibrated-entropy-bits (margin-f32 : :flonum)) => :flonum
  (let* ((ok? (and (flfinite? margin-f32) (fl>= margin-f32 0.0)))
         (mm  (if ok?
                (let ((v (inexact->exact (round (fl* (flmin 10.0 margin-f32) 1000.0)))))
                  (if (fixnum? v) (:- v :fixnum) 6000))
                -1)))
    (fl/ (exact->inexact (zpr-pruner-calibrated-entropy-mbits ok? mm)) 1000.0)))

;; ZPR-2: Full-Pyramid Zero-Miss Resident DFlash Equivalence.
(def (zpr-zero-miss-resident-dflash-regime?
       (inram-strided? : :boolean)
       (full-pyramid-live? : :boolean)
       (coal-ready? : :boolean)
       (cert-rank : :fixnum)
       (pressure-level : :fixnum)
       (swapout-pps : :fixnum)) => :boolean
  (or inram-strided?
      (and full-pyramid-live?
           coal-ready?
           (fx< (fxmax 0 cert-rank) 2)
           (fx= (fxmax 0 pressure-level) 0)
           (fx= (fxmax 0 swapout-pps) 0))))

;; ZPR-3a: Uncontaminated `tau(16)` observation guard (`active-blk >= 16 ∧ obs-b >= 9`).
(def (zpr-tau16-obs-valid?
       (cold-tape? : :boolean)
       (transient-miss-burst? : :boolean)
       (active-blk : :fixnum)
       (obs-b : :fixnum)) => :boolean
  (and (not cold-tape?)
       (not transient-miss-burst?)
       (fx>= active-blk 16)
       (fx>= obs-b 9)))

;; ZPR-3b: Unbiased single-wave `blk = 8 -> 16` calibration probe on calm resident regimes.
(def (zpr-wide-horizon-probe-admissible?
       (cfg-blk : :fixnum)
       (cur-blk : :fixnum)
       (tau16-calibrated? : :boolean)
       (obs-waves : :fixnum)
       (resident-zero-miss? : :boolean)
       (emp-p-milli : :fixnum)
       (max-need-k : :fixnum)
       (max-verify-cap : :fixnum)) => :boolean
  (and (fx>= cfg-blk 16)
       (fx= cur-blk 8)
       (not tau16-calibrated?)
       (fx>= obs-waves 2)
       resident-zero-miss?
       (fx>= emp-p-milli 650)
       (fx>= max-need-k 4)
       (or (fx= max-verify-cap 0) (fx>= max-verify-cap 16))))

;; ZPR-3c: Resident coalesced initial `tau(16)` prior aligned with `BoundedKl` `150%-175%` `u-cap`.
(def (zpr-resident-coal-init-tau16-milli
       (shortlist-active? : :boolean)
       (lane : :fixnum)
       (base-tau8-milli : :fixnum)
       (base-tau16-milli : :fixnum)) => :fixnum
  (def t8  (fxmax 0 base-tau8-milli))
  (def t16 (fxmax 0 base-tau16-milli))
  (def tgt (cond
             ((fx= lane 0) (if shortlist-active? 2450 2350))
             ((fx= lane 1) (if shortlist-active? 2800 2700))
             (else t16)))
  (fxmax t8 tgt))
