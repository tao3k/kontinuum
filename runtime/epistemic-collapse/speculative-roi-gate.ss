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
  InramDflashSpeculativeRoiPolicy.
  SuffixSpeculativeRoiPolicy.
  speculative-roi-policy-valid?
  speculative-roi-gate-renewal-reward-cost
  (struct-out speculative-roi-gate)
  make-speculative-roi-gate-from-policy
  speculative-roi-gate-reset!
  speculative-roi-gate-arm-canary!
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

;; In-RAM Strided DFlash carries fixed per-wave orchestration overhead calibrated
;; against steady-state B=1 (~1.12x wall tolerance) and short recovery probes (8..16).
(.def InramDflashSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   11200
  min-backoff: 8
  max-backoff: 16)

(.def SuffixSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10300
  min-backoff: 16
  max-backoff: 64)

;; Unbiased Renewal-Reward cost per accepted token (`E[T] / E[N]`):
;; refutes Jensen-biased `E[T/N] > E[T]/E[N]` on variable-length speculative waves.
(def (speculative-roi-gate-renewal-reward-cost
       (sum-time : :flonum)
       (sum-toks : :flonum)) => :flonum
  (fl/ (flmax 1e-3 sum-time) (flmax 1.0 sum-toks)))

;; mode: 0 = active, 1 = canary, 2 = probation
(defstruct speculative-roi-gate
  ((min-obs     : :fixnum)
   (margin-mult : :flonum)
   (min-backoff : :fixnum)
   (max-backoff : :fixnum)
   (eff-us      : :flonum)
   (time-ewma   : :flonum)
   (toks-ewma   : :flonum)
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
      0.0 0.0 0.0 0 0 e-lo 0 0)))

(def (speculative-roi-gate-reset! (g : speculative-roi-gate)) => :void
  (using (s g :- speculative-roi-gate)
    (set! s.eff-us 0.0)
    (set! s.time-ewma 0.0)
    (set! s.toks-ewma 0.0)
    (set! s.obs-cnt 0)
    (set! s.skip-rem 0)
    (set! s.backoff-cur s.min-backoff)
    (set! s.roi-skips 0)
    (set! s.mode 0))
  (void))

;; Wake an in-cooldown gate into a guarded canary probe on a detected entropy-drop phase shift.
(def (speculative-roi-gate-arm-canary! (g : speculative-roi-gate)) => :void
  (using (s g :- speculative-roi-gate)
    (set! s.skip-rem 0)
    (set! s.mode 1))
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
      (let* ((w-toks  (if admitted? (exact->inexact n-acc) 1.0))
             (raw-t   (if admitted?
                        (flmax 1e-3 (fl+ (flmax 0.0 draft-t)
                                         (fl+ (flmax 0.0 verify-t) (flmax 0.0 extra-t))))
                        (fl+ (flmax 0.0 draft-t) base-b1-t)))
             (w-time  (flmin raw-t (fl* (fl* 3.0 base-b1-t) w-toks)))
             (obs     (speculative-roi-gate-renewal-reward-cost w-time w-toks))
             (thr     (fl* s.margin-mult base-b1-t)))
        (cond
          ;; Canary probe (`mode = 1`): positive enters 1-wave probation (`mode = 2`);
          ;; negative doubles backoff up to `max-backoff`.
          ((fx= s.mode 1)
           (if (fl<= obs thr)
             (begin
               (set! s.time-ewma w-time)
               (set! s.toks-ewma w-toks)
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
             (let* ((t1 (if (fx= s.obs-cnt 0) w-time (fl+ (fl* 0.75 s.time-ewma) (fl* 0.25 w-time))))
                    (n1 (if (fx= s.obs-cnt 0) w-toks (fl+ (fl* 0.75 s.toks-ewma) (fl* 0.25 w-toks))))
                    (e1 (speculative-roi-gate-renewal-reward-cost t1 n1)))
               (set! s.time-ewma t1)
               (set! s.toks-ewma n1)
               (set! s.eff-us e1)
               (set! s.obs-cnt (fx+ s.obs-cnt 1))
               (set! s.backoff-cur s.min-backoff)
               (set! s.skip-rem 0)
               (set! s.mode 0))
             (begin
               (set! s.skip-rem s.backoff-cur)
               (set! s.mode 0))))
          ;; Active mode (`mode = 0`): unbiased Renewal-Reward `E[T]/E[N]` via paired EWMAs
          ;; `(time-ewma, toks-ewma)` with `min-obs` warm calibration floor.
          (else
           (let* ((cnt1 (fx+ s.obs-cnt 1))
                  (t1   (if (fx= s.obs-cnt 0) w-time (fl+ (fl* 0.75 s.time-ewma) (fl* 0.25 w-time))))
                  (n1   (if (fx= s.obs-cnt 0) w-toks (fl+ (fl* 0.75 s.toks-ewma) (fl* 0.25 w-toks))))
                  (eff1 (speculative-roi-gate-renewal-reward-cost t1 n1)))
             (set! s.time-ewma t1)
             (set! s.toks-ewma n1)
             (set! s.eff-us eff1)
             (set! s.obs-cnt cnt1)
             (when (and (fx>= cnt1 s.min-obs) (fl> eff1 thr))
               (set! s.backoff-cur s.min-backoff)
               (set! s.skip-rem s.min-backoff)
               (set! s.mode 0))))))))
  (void))
