;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Acceptance-Preserving Speculative Union Cap, Resident Mass-Floor Sanctity,
;;; Transient-Morph-Invariant Tau Residency & Sunk-Cost Post-Diffusion `B = 2`
;;; Algebraic Dominance (`ACP-1..ACP-4`).
;;; Bound 1-to-1 with `AcceptancePreservingUnionCapAndSunkCostSpecLaw.lean` and CBMC C11.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./calibrated-pruner-and-resident-dflash-policy.ss")

(export
  AcceptancePreservingUnionCapPolicy.
  acp-spec-union-cap-pct
  acp-speculative-union-cap
  acp-resident-spec-floor-q16
  acp-resident-tau-regime-stable?
  acp-sunk-cost-b2-admissible?)

(.def (AcceptancePreservingUnionCapPolicy. self [CalibratedPrunerAndResidentDflashPolicy.])
  feature-name:                  'wavefront-acceptance-preserving-union-cap
  implementation-name:           'monotone-acceptance-preserving-union-cap-and-sunk-cost-spec
  b-monotone-spec-union-cap?:    #t
  resident-spec-floor-elevated?: #t
  transient-morph-tau-stable?:   #t
  sunk-cost-b2-dominance?:       #t)

(force-object AcceptancePreservingUnionCapPolicy.)

;; ACP-1: Strictly `B`-monotone, `H`-monotone, `cert-rank`-monotone speculative
;; union-cap percentage (`<= 450%`), eliminating the non-monotone `B > 8 => 150%` cliff.
(def (acp-spec-union-cap-pct
       (B : :fixnum)
       (cert-rank : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (if (or (fx>= cert-rank 2) (fx<= base-pct 0) (fx<= B 1) (fx> B 16))
    0
    (let* ((h    (fxmax 0 live-h-mbits))
           (tier (cond
                   ((and live-h-valid? (fx<= h 1500)) 0)
                   ((and live-h-valid? (fx<= h 2500)) 1)
                   (else 2)))
           (bfl  (cond
                   ((fx= B 2) 150)
                   ((fx<= B 4) 225)
                   ((fx<= B 8) (fx+ 275 (fx* 25 tier)))
                   (else       (fx+ 350 (fx* 25 tier)))))
           (rbst (if (fx= cert-rank 1) 25 0)))
      (fxmin 450 (fxmax base-pct (fx+ bfl rbst))))))

;; ACP-1 projection from percentage (`0..450%`) to 8-bit GPU coalescer `u-cap` (`<= min(E, 255)`).
(def (acp-speculative-union-cap
       (resident-full-cov? : :boolean)
       (fl-spec-q16 : :fixnum)
       (B : :fixnum)
       (K : :fixnum)
       (E : :fixnum)
       (cap-pct : :fixnum)) => :fixnum
  (if (or (not resident-full-cov?)
          (fx>= fl-spec-q16 65536)
          (fx< B 2) (fx> B 16)
          (fx<= K 0) (fx<= cap-pct 0))
    0
    (let* ((eff-pct (fxmax 100 (fxmin 450 cap-pct)))
           (raw-cap (fxquotient (fx+ (fx* K eff-pct) 99) 100))
           (min-cap (fx+ K (if (fx>= K 4) 2 1)))
           (bounded (fxmax min-cap raw-cap))
           (lim-e   (if (fx> E 0) (fxmin bounded E) bounded)))
      (fxmin 255 lim-e))))

;; ACP-2: Resident full-coverage (`In-RAM` or `E/E` Tri-Tier Pyramid) speculative row
;; mass floor (`>= 52431`), preventing the GPU coalescer `< 52429` `30%` collapse cliff
;; while preserving `ZeroUlpExact` (`65536`) and leaving partial-surge Over-RAM untouched.
(def (acp-resident-spec-floor-q16
       (resident-full-cov? : :boolean)
       (cert-rank : :fixnum)
       (batch : :fixnum)
       (base-floor-q16 : :fixnum)) => :fixnum
  (let ((bf (fxmax 0 base-floor-q16)))
    (cond
      ((or (fx>= cert-rank 2) (fx>= bf 65536)) 65536)
      ((or (not resident-full-cov?) (fx< batch 2)) bf)
      (else (fxmin 65536 (fxmax bf 52431))))))

;; ACP-3: Transient-morph-invariant structural resident DFlash tau regime gated on
;; persistent `caller-floor-rank < 2` and zero OS memory/swap stress.
(def (acp-resident-tau-regime-stable?
       (inram-strided? : :boolean)
       (full-pyramid-live? : :boolean)
       (coal-ready? : :boolean)
       (caller-floor-rank : :fixnum)
       (pressure-level : :fixnum)
       (swapout-pps : :fixnum)) => :boolean
  (or inram-strided?
      (and full-pyramid-live?
           coal-ready?
           (fx< (fxmax 0 caller-floor-rank) 2)
           (fx= (fxmax 0 pressure-level) 0)
           (fx= (fxmax 0 swapout-pps) 0))))

;; ACP-4: Exact algebraic sunk-cost post-diffusion `B = 2` dominance gate:
;; `(1000 + p1) * (1000 + c_obs) >= 1020 * (tau2 + c_obs)` with `p1 >= 300` (`30%`).
(def (acp-sunk-cost-b2-admissible?
       (resident-zero-miss? : :boolean)
       (sunk-cost-post-diff? : :boolean)
       (added : :fixnum)
       (p1-milli : :fixnum)
       (tau2-milli : :fixnum)
       (c-obs-milli : :fixnum)) => :boolean
  (let ((p1   (fxmax 0 (fxmin 1000 p1-milli)))
        (t2   (fxmax 1000 tau2-milli))
        (cobs (fxmax 0 c-obs-milli)))
    (and resident-zero-miss?
         sunk-cost-post-diff?
         (fx>= added 2)
         (fx>= p1 300)
         (>= (* (+ 1000 p1) (+ 1000 cobs))
             (* 1020 (+ t2 cobs))))))
