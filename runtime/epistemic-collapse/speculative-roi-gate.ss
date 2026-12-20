;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified POO-Parameterized Zero-Regret Online Speculative ROI Gate
;;;
;;; Single source of truth for online `ms/tok` break-even admission across all
;;; speculative drafters (MTP, DFlash, and Suffix/Context):
;;;   - Demand-driven admission (`speculative-roi-gate-admit?`): MUST only be
;;;     invoked when the drafter is actually selected, guaranteeing zero
;;;     cooldown-counter leakage across unselected waves.
;;;   - Full end-to-end latency accounting (`draft-us + verify-us + extra-us`):
;;;     never hides drafter execution time (MTP draft, DFlash diffusion/ground,
;;;     or entropy-blocked wasted drafts).
;;;   - Cold-tape isolation: one-time tape compilation (`cold-tape? = #t`) is a
;;;     strict no-op that never poisons steady-state EWMA or clears an armed canary.
;;;   - 1-wave probation fluke rejection + 2-wave regime-shift liveness +
;;;     exponential canary backoff (`min-backoff -> 2x -> ... -> max-backoff`).
;;;
;;; Formally verified 1-to-1 with:
;;;   - Lean 4: `dev/proofs/lean/ShannonEntropyBpat/UnifiedSpeculativeRoiGateSafety.lean`
;;;   - Quint:  `dev/proofs/quint/shannon-entropy-bpat/unified_speculative_roi_gate_spec.qnt`

(import (only-in :clan/poo/object .def .@ .o))

(export
  SpeculativeRoiPolicyContract
  MtpSpeculativeRoiPolicy.
  OverramMtpSpeculativeRoiPolicy.
  DflashSpeculativeRoiPolicy.
  SuffixSpeculativeRoiPolicy.
  speculative-roi-policy-valid?
  (struct-out speculative-roi-gate)
  make-speculative-roi-gate-from-policy
  speculative-roi-gate-reset!
  speculative-roi-gate-admit?
  speculative-roi-gate-observe!
  speculative-roi-gate-in-cooldown?)

(declare (block) (standard-bindings) (extended-bindings))

(def (speculative-roi-policy-valid?
       (min-obs : :fixnum)
       (margin-bp : :fixnum)
       (min-backoff : :fixnum)
       (max-backoff : :fixnum)) => :boolean
  (and (fx>= min-obs 2)
       (fx>= margin-bp 10000)
       (fx<= margin-bp 12500)
       (fx>= min-backoff 4)
       (fx<= min-backoff max-backoff)
       (fx<= max-backoff 256)))

(.def SpeculativeRoiPolicyContract
  min-obs:     4
  margin-bp:   10200
  min-backoff: 16
  max-backoff: 64)

(.def MtpSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10200
  min-backoff: 16
  max-backoff: 64)

;; Over-RAM models pay higher multi-token expert-slab verification cost (`~3.5x B=1`),
;; so doubling max-backoff to 128 bounds worst-case probe overhead to `<= 2.2%` of B=1.
(.def OverramMtpSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10200
  min-backoff: 16
  max-backoff: 128)

(.def DflashSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10300
  min-backoff: 16
  max-backoff: 64)

(.def SuffixSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10300
  min-backoff: 16
  max-backoff: 64)

;; mode: 0 = active, 1 = canary, 2 = probation
(defstruct speculative-roi-gate
  ((min-obs     : :fixnum)
   (margin-mult : :flonum)
   (min-backoff : :fixnum)
   (max-backoff : :fixnum)
   (eff-us      : :flonum)
   (obs-cnt     : :fixnum)
   (skip-rem    : :fixnum)
   (backoff-cur : :fixnum)
   (roi-skips   : :fixnum)
   (mode        : :fixnum))
  transparent: #t final: #t)

(def (make-speculative-roi-gate-from-policy (pol : :t := MtpSpeculativeRoiPolicy.))
  => speculative-roi-gate
  (let* ((mo  (:- (.@ pol min-obs) :fixnum))
         (mbp (:- (.@ pol margin-bp) :fixnum))
         (lo  (:- (.@ pol min-backoff) :fixnum))
         (hi  (:- (.@ pol max-backoff) :fixnum))
         (ok? (speculative-roi-policy-valid? mo mbp lo hi))
         (e-mo (if ok? mo 4))
         (e-bp (if ok? mbp 10200))
         (e-lo (if ok? lo 16))
         (e-hi (if ok? hi 64)))
    (make-speculative-roi-gate
      e-mo (fl/ (exact->inexact e-bp) 10000.0) e-lo e-hi
      0.0 0 0 e-lo 0 0)))

(def (speculative-roi-gate-reset! (g : speculative-roi-gate)) => :void
  (using (s g :- speculative-roi-gate)
    (set! s.eff-us 0.0)
    (set! s.obs-cnt 0)
    (set! s.skip-rem 0)
    (set! s.backoff-cur s.min-backoff)
    (set! s.roi-skips 0)
    (set! s.mode 0))
  (void))

(def (speculative-roi-gate-in-cooldown? (g : speculative-roi-gate)) => :boolean
  (fx> (speculative-roi-gate-skip-rem g) 0))

;; Demand-driven admission: call ONLY when this drafter is actually eligible & chosen.
(def (speculative-roi-gate-admit?
       (g : speculative-roi-gate)
       (calibrated? : :boolean := #t)) => :boolean
  (using (s g :- speculative-roi-gate)
    (cond
      ((not calibrated?) #f)
      ((fx> s.skip-rem 0)
       (let ((rem1 (fx- s.skip-rem 1)))
         (set! s.skip-rem rem1)
         (set! s.roi-skips (fx+ s.roi-skips 1))
         (set! s.mode (if (fx= rem1 0) 1 0))
         #f))
      (else #t))))

;; Full end-to-end observation in consistent latency units (either all `us` or all `ms`):
;;   - `admitted? = #t`: `obs = (draft + verify + extra) / n-acc`
;;   - `admitted? = #f`: `obs = draft + base-b1` (accounts for wasted entropy-blocked draft)
;; Cold-tape observations (`cold-tape? = #t`) are strict no-ops.
(def (speculative-roi-gate-observe!
       (g : speculative-roi-gate)
       (admitted? : :boolean)
       (n-acc : :fixnum)
       (draft-t : :flonum)
       (verify-t : :flonum)
       (extra-t : :flonum)
       (base-b1-t : :flonum)
       (cold-tape? : :boolean := #f)
       (calibrated? : :boolean := #t)) => :void
  (using (s g :- speculative-roi-gate)
    (when (and (not cold-tape?) calibrated? (fl> base-b1-t 0.0) (fx> n-acc 0))
      (let* ((raw-obs (if admitted?
                        (fl/ (flmax 1e-3 (fl+ (flmax 0.0 draft-t)
                                              (fl+ (flmax 0.0 verify-t) (flmax 0.0 extra-t))))
                             (exact->inexact n-acc))
                        (fl+ (flmax 0.0 draft-t) base-b1-t)))
             (obs     (flmin raw-obs (fl* 3.0 base-b1-t)))
             (thr     (fl* s.margin-mult base-b1-t)))
        (cond
          ;; Canary probe (`mode = 1`): positive enters 1-wave probation (`mode = 2`);
          ;; negative doubles backoff up to `max-backoff`.
          ((fx= s.mode 1)
           (if (fl<= obs thr)
             (begin
               (set! s.eff-us obs)
               (set! s.obs-cnt 1)
               (set! s.skip-rem 0)
               (set! s.mode 2))
             (let ((nxt (fxmin s.max-backoff (fxmax s.min-backoff (fx* s.backoff-cur 2)))))
               (set! s.backoff-cur nxt)
               (set! s.skip-rem nxt)
               (set! s.mode 0))))
          ;; 1-wave probation (`mode = 2`): confirms real regime shift (resets backoff to min)
          ;; or immediately rejects a 1-wave fluke back into cooldown without burning `min-obs` waves.
          ((fx= s.mode 2)
           (if (fl<= obs thr)
             (begin
               (set! s.eff-us (if (fx= s.obs-cnt 0) obs (fl+ (fl* 0.75 s.eff-us) (fl* 0.25 obs))))
               (set! s.obs-cnt (fx+ s.obs-cnt 1))
               (set! s.backoff-cur s.min-backoff)
               (set! s.skip-rem 0)
               (set! s.mode 0))
             (begin
               (set! s.skip-rem s.backoff-cur)
               (set! s.mode 0))))
          ;; Active mode (`mode = 0`): EWMA tracking with `min-obs` warm calibration floor.
          (else
           (let ((cnt1 (fx+ s.obs-cnt 1))
                 (eff1 (if (fx= s.obs-cnt 0) obs (fl+ (fl* 0.75 s.eff-us) (fl* 0.25 obs)))))
             (set! s.eff-us eff1)
             (set! s.obs-cnt cnt1)
             (when (and (fx>= cnt1 s.min-obs) (fl> eff1 thr))
               (set! s.backoff-cur s.min-backoff)
               (set! s.skip-rem s.min-backoff)
               (set! s.mode 0))))))))
  (void))
