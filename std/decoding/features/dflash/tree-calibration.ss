;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 `Std.Decoding` DFlash Calibration, Fréchet-Coupled Survival,
;;; Tau Stratification, Adaptive Fork Gating, & Hardware-Quantum Fill Math
;;; (`std/decoding/features/dflash/tree-calibration.ss`).
;;;
;;; Re-exported transparently by `tree-builder.ss`.
;;; Strictly Tier-1 pure Gerbil Scheme: ZERO `runtime/`, ZERO `kernel/`,
;;; ZERO `models/`, ZERO `server/`, ZERO C/FFI, ZERO GPU buffer handles.

(import (prefix-in "../../objects.ss" dec.))

(export
  rejected-draft-commits-buffer?
  pre-draft-entropy-admissible?
  adaptive-pre-draft-gate-mbits
  adaptive-pre-draft-admissible?
  dual-regime-warm-prime-complete?
  next-emp-p-ewma
  right-censored-emp-p
  marginal-obs-ms
  veto-next-emp-p
  canary-cooldown-cap
  entropy-drop-wakeup?
  linear-cal-el
  width-admissible?
  sunk-cost-width-admissible?
  single-authority-admissible?
  calibrated-diffusion-el
  telescoping-calibrated-el
  update-diffusion-cal-q16
  update-right-censored-cal-q16
  cert-stratified-tau-select
  cert-stratified-tau-update!
  cert-stratified-tau-update
  monotone-tau-triple
  monotone-tau-quad
  adaptive-max-forks
  adaptive-fork-prob-floor
  moe-aware-max-forks
  moe-aware-fork-prob-floor
  quantum-ceiling
  exact-tile-quantum-ceiling
  adaptive-quantum-ratio-bps
  adaptive-quantum-ratio-bps-v2
  quantum-fill-width
  tier-aware-quantum-fill-width
  select-entropy-gated-span
  +cal-q16-min+
  +frechet-cal-q16-max+
  +cal-b2-q16-init+
  +cal-b2-q16-max+
  effective-cal-q16-cap
  width-aware-cal-q16-cap
  decoupled-cal-select
  update-decoupled-b2-cal-q16
  update-decoupled-frechet-cal-q16
  frechet-coupled-step
  conditional-diffusion-step
  flat-tile-sunk-cost-fill-width)

;; Exact Shannon linear-expectation truncation & Maxwell's Demon guard:
;; Given parallel per-slot top-1 probabilities `probs[0..n-1]` for draft slots `1..n`,
;; computes exact cumulative survival `pi_r = prod_{j=1..r} probs[j-1]` and
;; `E[L(k)] = 1 + sum_{r=1..k} pi_r`, selecting `k* in [0..min(n, max-j)]` that
;; strictly maximizes `E[L(k)] / (tau(k+1) + obs/t1) > 1.0 + eps` (else `0` -> `B=1`!).
(def (select-entropy-gated-span (probs : :f32vector)
                                (n-slots : :fixnum)
                                (max-j : :fixnum)
                                (obs-ms : :flonum)
                                (t1-ms : :flonum)
                                (tau-fn : :procedure)
                                (eps : :flonum := 0.03)
                                (max-obs-frac : :flonum := 0.25))
  (let* ((cap     (fxmin n-slots max-j))
         (t1      (flmax 0.5 t1-ms))
         (c-obs   (fl/ (flmax 0.0 obs-ms) t1)))
    (if (fl> c-obs max-obs-frac)
      (values 0 1.0)
      (let lp ((k 1) (pi 1.0) (el 1.0) (best-k 0) (best-g (fl+ 1.0 eps)) (best-el 1.0))
        (if (fx> k cap)
          (values best-k best-el)
          (let* ((p     (flmax 0.0 (flmin 1.0 (f32vector-ref probs (fx- k 1)))))
                 (pi2   (fl* pi p))
                 (el2   (fl+ el pi2))
                 (tau-b (flmax 1.0 (:- (tau-fn (fx+ k 1)) :flonum)))
                 (gain  (fl/ el2 (fl+ tau-b c-obs))))
            (if (and (fl<= c-obs max-obs-frac) (fl> el2 1.0) (fl> gain best-g))
              (lp (fx+ k 1) pi2 el2 k gain el2)
              (lp (fx+ k 1) pi2 el2 best-k best-g best-el))))))))

;; Pure Rejected-Draft Buffer Immutability guard:
;; caller `out-toks`/`out-pars` MUST NOT be mutated unless `selected-width > 1`.
(def (rejected-draft-commits-buffer? (selected-width : :fixnum)) => :boolean
  (fx> selected-width 1))

;; Pure Maxwell's Demon Pre-Draft Live-Entropy Gate (`1850` mbits default).
(def +pre-draft-h-gate-mbits+ 1850)

(def (pre-draft-entropy-admissible? (live-h-valid? : :boolean)
                                    (live-h-mbits : :fixnum)
                                    (h-gate-mbits : :fixnum := +pre-draft-h-gate-mbits+)
                                    (force-unthrottled? : :boolean := #f)) => :boolean
  (or force-unthrottled?
      (not live-h-valid?)
      (fx<= live-h-mbits h-gate-mbits)))

(def (adaptive-pre-draft-gate-mbits (inram-strided? : :boolean)) => :fixnum
  (if inram-strided? 4500 +pre-draft-h-gate-mbits+))

(def (adaptive-pre-draft-admissible?
       (inram-strided? : :boolean)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (pre-draft-skips : :fixnum)
       (canary-interval : :fixnum)
       (force-unthrottled? : :boolean := #f)) => :boolean
  (or force-unthrottled?
      (not live-h-valid?)
      (and (fx> canary-interval 0) (fx>= pre-draft-skips canary-interval))
      (fx<= live-h-mbits (adaptive-pre-draft-gate-mbits inram-strided?))))

(def (dual-regime-warm-prime-complete?
       (short-ctx-primed? : :boolean)
       (splitk-primed? : :boolean)) => :boolean
  (and short-ctx-primed? splitk-primed?))

;; Pure Unverified-Block `emp-p-ewma` Isolation.
(def (next-emp-p-ewma (prev-emp-p : :flonum) (verified? : :boolean) (obs-p : :flonum)) => :flonum
  (if (not verified?)
    prev-emp-p
    (let ((cl (flmax 0.25 (flmin 0.95 obs-p))))
      (fl+ (fl* 0.7 prev-emp-p) (fl* 0.3 cl)))))

;; Exact right-censored geometric MLE.
(def (right-censored-emp-p (n-acc : :fixnum) (prop-width : :fixnum)) => :flonum
  (let* ((m      (fxmax 1 (fx- prop-width 1)))
         (s      (fxmax 0 (fxmin m (fx- n-acc 1))))
         (trials (fxmax 1 (fxmin m (fxmax 1 n-acc))))
         (raw    (fl/ (exact->inexact s) (exact->inexact trials))))
    (flmax 0.25 (flmin 0.95 raw))))

;; Marginal Maxwell's Demon observer cost isolation.
(def (marginal-obs-ms (waited-ms : :flonum) (clean-diff-ms : :flonum)
                      (had-pending-async-ground? : :boolean)) => :flonum
  (let ((w (flmax 0.01 waited-ms)))
    (if (and had-pending-async-ground? (fl> clean-diff-ms 0.01))
      (flmin w clean-diff-ms)
      w)))

;; Deadlock-free loop-veto `emp-p-ewma` update.
(def (veto-next-emp-p (prev-emp-p : :flonum) (had-spec-drop? : :boolean)) => :flonum
  (if had-spec-drop?
    (flmin prev-emp-p 0.65)
    prev-emp-p))

;; Residency-adaptive canary backoff ceiling.
(def (canary-cooldown-cap (inram-strided? : :boolean)) => :fixnum
  (if inram-strided? 8 32))

;; Edge-triggered Shannon low-entropy phase-transition wakeup.
(def (entropy-drop-wakeup? (inram-strided? : :boolean)
                           (veto-cd-rem : :fixnum)
                           (canary-cd-rem : :fixnum)
                           (live-h-valid? : :boolean)
                           (live-h-mbits : :fixnum)
                           (backoff-h-mbits : :fixnum)) => :boolean
  (and inram-strided?
       (fx= veto-cd-rem 0)
       (fx> canary-cd-rem 0)
       live-h-valid?
       (fx<= live-h-mbits 650)
       (fx<= (fx+ live-h-mbits 250) backoff-h-mbits)))

;; Linear net-gain calibration.
(def (linear-cal-el (raw-el : :flonum) (cal-scale : :flonum)) => :flonum
  (let ((cs (flmax 0.50 (flmin 1.0 cal-scale))))
    (if (fl<= raw-el 1.0)
      1.0
      (fl+ 1.0 (fl* (fl- raw-el 1.0) cs)))))

;; Pure Maxwell's Demon width admission predicate.
(def (width-admissible? (el : :flonum) (tau : :flonum) (c-obs : :flonum)
                        (eps : :flonum := 0.03) (max-obs-frac : :flonum := 0.25)) => :boolean
  (and (fl<= c-obs max-obs-frac)
       (fl> el 1.0)
       (fl> (fl/ el (fl+ (flmax 1.0 tau) (flmax 0.0 c-obs))) (fl+ 1.0 eps))))

;; Bellman-optimal post-diffusion sunk-cost width admission.
(def (sunk-cost-width-admissible? (el : :flonum) (tau : :flonum) (c-obs : :flonum)
                                  (eps : :flonum := 0.02) (max-obs-frac : :flonum := 0.60)) => :boolean
  (let ((co (flmax 0.0 c-obs))
        (tb (flmax 1.0 tau)))
    (and (fl<= co max-obs-frac)
         (fl> el 1.0)
         (fl> (fl* el (fl+ 1.0 co))
              (fl* (fl+ 1.0 eps) (fl+ tb co))))))

;; Single-authority pre-diffusion gate.
(def (single-authority-admissible? (inram-strided? : :boolean)
                                   (force-unthrottled? : :boolean)
                                   (roi-admitted? : :boolean)
                                   (veto-cd-rem : :fixnum)
                                   (inner-cd-rem : :fixnum)
                                   (overram-pre-draft-ok? : :boolean)) => :boolean
  (cond
    (force-unthrottled? #t)
    ((not roi-admitted?) #f)
    ((fx> veto-cd-rem 0) #f)
    (inram-strided? #t)
    (else (and (fx= inner-cd-rem 0) overram-pre-draft-ok?))))

;; Pure Parallel-Block-Diffusion Marginal->Conditional Calibration constants & laws.
(def +cal-q16-min+         65536)  ;; 1.00x
(def +cal-q16-init+        78643)  ;; 1.20x
(def +cal-b2-q16-init+     dec.+cal-b2-init+)
(def +cal-b2-q16-max+      dec.+cal-b2-max+)
(def +cal-q16-max+        108134)  ;; 1.65x
(def +rc-cal-q16-max+     147456)  ;; 2.25x
(def +frechet-cal-q16-max+ 88474)  ;; 1.35x
(def +rc-cal-step+          8192)  ;; +0.125x
(def +cal-obs-floor+       55705)  ;; 0.85x
(def +cal-p1-floor+         0.30)

(def (effective-cal-q16-cap (emp-p : :flonum)) => :fixnum
  (if (fl> emp-p 0.0) +frechet-cal-q16-max+ +rc-cal-q16-max+))

(def (width-aware-cal-q16-cap (k : :fixnum) (emp-p : :flonum)) => :fixnum
  (if (and (fx>= k 3) (fl> emp-p 0.0))
    +frechet-cal-q16-max+
    +rc-cal-q16-max+))

(def (decoupled-cal-select (k : :fixnum) (emp-p : :flonum)
                           (cal-b2-q16 : :fixnum) (cal-fr-q16 : :fixnum)) => :fixnum
  (if (and (fx>= k 3) (fl> emp-p 0.0))
    (fxmax +cal-q16-min+ (fxmin +frechet-cal-q16-max+ cal-fr-q16))
    (fxmax +cal-q16-min+ (fxmin +rc-cal-q16-max+ cal-b2-q16))))

;; Exact Fréchet-Coupled Non-Autoregressive Block-Diffusion Survival.
(def (frechet-coupled-step (pi-prev : :flonum) (p-slot : :flonum) (emp-p : :flonum)) => :flonum
  (let* ((pp  (flmax 0.0 (flmin 1.0 pi-prev)))
         (ps  (flmax 0.0 (flmin 1.0 p-slot)))
         (ep  (flmax 0.25 (flmin 0.92 emp-p)))
         (ind (fl* pp ps))
         (cnd (flmin (fl* pp ep) ps)))
    (flmin pp (flmax ind cnd))))

;; Margin-Aware Conditional Diffusion Survival (`SingleStreamSuperwaveRooflineLaw.lean`):
;; on `depth >= 2` resident zero-miss regimes, distinguishes clear greedy separation
;; (`p0 >= 0.12 && p0 >= 2 * p1`) from bimodal slots (`p0 < 2 * p1`), preventing
;; over-dispersed marginal clamping from truncating sunk-cost `B_d = 16` spines.
;; Strictly invariant to `frechet-coupled-step` on Over-RAM and bimodal slots.
(def (conditional-diffusion-step
       (pi-prev : :flonum) (p0 : :flonum) (p1 : :flonum)
       (emp-p : :flonum) (depth : :fixnum) (resident-zero-miss? : :boolean)) => :flonum
  (let* ((pp (flmax 0.0 (flmin 1.0 pi-prev)))
         (q0 (flmax 0.0 (flmin 1.0 p0)))
         (q1 (flmax 0.0 (flmin 1.0 p1))))
    (cond
      ((fl<= emp-p 0.0) (fl* pp q0))
      ((or (not resident-zero-miss?) (fx<= depth 1))
       (frechet-coupled-step pp q0 emp-p))
      (else
       (let* ((ep (flmax 0.25 (flmin 0.92 emp-p)))
              (clear-margin? (and (fl>= q0 0.12) (fl>= q0 (fl* 2.0 q1)))))
         (if (and clear-margin? (fl> ep q0))
           (let ((blend-p (flmin ep (flmax q0 (fl/ (fl+ (fl* 2.0 ep) q0) 3.0)))))
             (flmin pp (fl* pp blend-p)))
           (frechet-coupled-step pp q0 emp-p)))))))

;; Flat-Tile Sunk-Cost Quantum Fill (`SingleStreamSuperwaveRooflineLaw.lean`):
;; promotes across `BM=8` and `B=16` on resident zero-miss regimes when marginal
;; verify latency is `<= 6%` AND calibrated renewal reward strictly improves.
(def (flat-tile-sunk-cost-fill-width
       (resident-zero-miss? : :boolean)
       (best-k : :fixnum) (added : :fixnum)
       (tau-base-m : :fixnum) (tau-ceil-m : :fixnum)
       (el-base-m : :fixnum) (el-ceil-m : :fixnum) (c-obs-m : :fixnum)) => :fixnum
  (if (or (not resident-zero-miss?) (fx< best-k 3) (fx<= added best-k))
    best-k
    (let ((q-ceil (cond
                    ((and (fx< best-k 8) (fx>= added 8)) 8)
                    ((and (fx< best-k 16) (fx>= added 16)) 16)
                    (else best-k))))
      (if (and (fx> q-ceil best-k)
               (fx> tau-base-m 0) (fx> tau-ceil-m 0)
               (<= (* tau-ceil-m 1000) (* tau-base-m 1060))
               (> (* el-ceil-m (+ tau-base-m c-obs-m))
                  (* el-base-m (+ tau-ceil-m c-obs-m))))
        q-ceil
        best-k))))

(def (calibrated-diffusion-el (raw-el : :flonum) (p1 : :flonum)
                              (width : :fixnum) (cal-q16 : :fixnum)
                              (max-q16 : :fixnum := +rc-cal-q16-max+)) => :flonum
  (let* ((w   (exact->inexact (fxmax 1 width)))
         (rel (flmax 1.0 (flmin w raw-el)))
         (hi  (fxmax +cal-q16-min+ (fxmin +rc-cal-q16-max+ max-q16)))
         (cq  (if (fl< p1 +cal-p1-floor+)
                +cal-q16-min+
                (fxmax +cal-q16-min+ (fxmin hi cal-q16))))
         (cf  (fl/ (exact->inexact cq) 65536.0)))
    (flmin w (fl+ 1.0 (fl* (fl- rel 1.0) cf)))))

;; Monotone telescoping stochastic-dominance calibrated expected length
;; (`TelescopingCalibrationAndLinearTapePrewarmLaw.lean` Section 1):
;; preserves exact `B = 2` Bernoulli calibration across all `k >= 2` while
;; applying Fréchet tail calibration strictly to `(raw-el-k - raw-el-2)`,
;; eliminating the non-monotone `k = 2 -> k = 3` cliff when `cal-b2 > cal-fr`.
(def (telescoping-calibrated-el (raw-el2 : :flonum) (raw-el-k : :flonum)
                                (p1 : :flonum) (width : :fixnum) (emp-p : :flonum)
                                (cal-b2-q16 : :fixnum) (cal-fr-q16 : :fixnum)) => :flonum
  (cond
    ((fx<= width 1) 1.0)
    ((fl<= emp-p 0.0)
     (calibrated-diffusion-el raw-el-k p1 width cal-b2-q16 +rc-cal-q16-max+))
    (else
     (let* ((w      (exact->inexact width))
            (el2    (flmax 1.0 (flmin 2.0 raw-el2)))
            (el-k   (flmax el2 (flmin w raw-el-k)))
            (d1     (fl- el2 1.0))
            (d-tail (fl- el-k el2))
            (c-b2   (if (fl< p1 +cal-p1-floor+)
                      1.0
                      (fl/ (exact->inexact (fxmax +cal-q16-min+ (fxmin +cal-b2-q16-max+ cal-b2-q16))) 65536.0)))
            (c-fr   (if (fl< p1 +cal-p1-floor+)
                      1.0
                      (fl/ (exact->inexact (fxmax +cal-q16-min+ (fxmin +frechet-cal-q16-max+ cal-fr-q16))) 65536.0))))
       (flmin w (fl+ 1.0 (fl+ (fl* d1 c-b2) (fl* d-tail c-fr))))))))

(def (update-diffusion-cal-q16 (prev-q16 : :fixnum) (real-acc : :fixnum)
                               (raw-el : :flonum)) => :fixnum
  (let* ((pq   (fxmax +cal-q16-min+ (fxmin +cal-q16-max+ prev-q16)))
         (d-r  (flmax 0.0 (fl- (exact->inexact (fxmax 1 real-acc)) 1.0)))
         (d-0  (flmax 0.0 (fl- (flmax 1.0 raw-el) 1.0)))
         (obs  (inexact->exact (round (fl* (fl/ (fl+ d-r 0.25) (fl+ d-0 0.25)) 65536.0))))
         (oc   (fxmax +cal-obs-floor+ (fxmin +cal-q16-max+ obs)))
         (nxt  (fxquotient (fx+ (fx* 3 pq) oc) 4)))
    (fxmax +cal-q16-min+ (fxmin +cal-q16-max+ nxt))))

(def (update-right-censored-cal-q16 (prev-q16 : :fixnum) (real-acc : :fixnum)
                                    (raw-el : :flonum) (prop-width : :fixnum)) => :fixnum
  (let* ((pq   (fxmax +cal-q16-min+ (fxmin +rc-cal-q16-max+ prev-q16)))
         (d-r  (flmax 0.0 (fl- (exact->inexact (fxmax 1 real-acc)) 1.0)))
         (d-0  (flmax 0.0 (fl- (flmax 1.0 raw-el) 1.0)))
         (obs  (inexact->exact (round (fl* (fl/ (fl+ d-r 0.25) (fl+ d-0 0.25)) 65536.0))))
         (oc   (fxmax +cal-obs-floor+ (fxmin +rc-cal-q16-max+ obs)))
         (ewma (fxquotient (fx+ (fx* 3 pq) oc) 4))
         (nxt  (if (and (fx>= prop-width 2) (fx>= real-acc prop-width))
                 (fxmax ewma (fx+ pq +rc-cal-step+))
                 ewma)))
    (fxmax +cal-q16-min+ (fxmin +rc-cal-q16-max+ nxt))))

(def (update-decoupled-b2-cal-q16 (prev-b2-q16 : :fixnum) (real-acc : :fixnum)
                                  (raw-b2-el : :flonum) (prop-width : :fixnum)) => :fixnum
  (let ((p1-milli (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 (fl- raw-b2-el 1.0))) 1000.0)))))
    (dec.unbiased-b2-cal-q16 prev-b2-q16 real-acc p1-milli prop-width)))

(def (update-decoupled-frechet-cal-q16 (prev-fr-q16 : :fixnum) (real-acc : :fixnum)
                                       (raw-el : :flonum) (prop-width : :fixnum)) => :fixnum
  (if (fx>= prop-width 3)
    (let* ((pq   (fxmax +cal-q16-min+ (fxmin +frechet-cal-q16-max+ prev-fr-q16)))
           (d-r  (flmax 0.0 (fl- (exact->inexact (fxmax 1 real-acc)) 1.0)))
           (d-0  (flmax 0.0 (fl- (flmax 1.0 raw-el) 1.0)))
           (obs  (inexact->exact (round (fl* (fl/ (fl+ d-r 0.25) (fl+ d-0 0.25)) 65536.0))))
           (oc   (fxmax +cal-obs-floor+ (fxmin +frechet-cal-q16-max+ obs)))
           (ewma (fxquotient (fx+ (fx* 3 pq) oc) 4))
           (nxt  (if (fx>= real-acc prop-width)
                   (fxmax ewma (fx+ pq +rc-cal-step+))
                   ewma)))
      (fxmax +cal-q16-min+ (fxmin +frechet-cal-q16-max+ nxt)))
    (fxmax +cal-q16-min+ (fxmin +frechet-cal-q16-max+ prev-fr-q16))))

;; Certificate-stratified `tau(certRank, B)` and monotone projections.
(def (cert-stratified-tau-select (v : :f64vector) (cert-rank : :fixnum)) => :flonum
  (let ((idx (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2))))
    (f64vector-ref v idx)))

(def (cert-stratified-tau-update! (v : :f64vector) (cert-rank : :fixnum) (obs-tau : :flonum)) => :flonum
  (let* ((idx     (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2)))
         (cur     (flmax 0.85 (flmin 6.0 (f64vector-ref v idx))))
         (hi-step (fl* cur 1.35))
         (capped  (flmin obs-tau hi-step))
         (cl      (flmax 0.85 (flmin 6.0 capped)))
         (nxt     (flmax 0.85 (flmin 6.0 (fl+ (fl* 0.80 cur) (fl* 0.20 cl))))))
    (f64vector-set! v idx nxt)
    nxt))

(def (cert-stratified-tau-update (v : :f64vector) (cert-rank : :fixnum) (obs-tau : :flonum)) => :f64vector
  (let ((cp (f64vector-copy v)))
    (cert-stratified-tau-update! cp cert-rank obs-tau)
    cp))

(def (monotone-tau-triple (t2 : :flonum) (t4 : :flonum) (t8 : :flonum))
  (let* ((e8 (flmax 1.0 t8))
         (e4 (flmin e8 (flmax 1.0 t4)))
         (e2 (flmin e4 (flmax 1.0 t2))))
    (values e2 e4 e8)))

(def (monotone-tau-quad (t2 : :flonum) (t4 : :flonum) (t8 : :flonum) (t16 : :flonum))
  (let* ((e16 (flmax 1.0 t16))
         (e8  (flmin e16 (flmax 1.0 t8)))
         (e4  (flmin e8  (flmax 1.0 t4)))
         (e2  (flmin e4  (flmax 1.0 t2))))
    (values e2 e4 e8 e16)))

;; Conditional-entropy adaptive fork budget & hardware-quantum dark-slot filling.
(def (adaptive-max-forks (p0-1-milli : :fixnum) (allow-branch? : :boolean)) => :fixnum
  (cond
    ((not allow-branch?) 0)
    ((fx>= p0-1-milli 920) 1)
    ((fx>= p0-1-milli 700) 2)
    (else 3)))

(def (adaptive-fork-prob-floor (p0-1-milli : :fixnum) (allow-branch? : :boolean)) => :flonum
  (cond
    ((not allow-branch?) 1.01)
    ((fx>= p0-1-milli 920) 0.16)
    ((fx>= p0-1-milli 700) 0.12)
    (else 0.10)))

(def (moe-aware-max-forks (p0-1-milli : :fixnum) (allow-branch? : :boolean) (is-moe? : :boolean := #f)) => :fixnum
  (dec.moe-aware-max-forks p0-1-milli allow-branch? is-moe?))

(def (moe-aware-fork-prob-floor (p0-1-milli : :fixnum) (allow-branch? : :boolean) (is-moe? : :boolean := #f)) => :flonum
  (fl/ (exact->inexact (dec.moe-aware-fork-prob-floor-milli p0-1-milli allow-branch? is-moe?)) 1000.0))

(def (quantum-ceiling (k : :fixnum) (added : :fixnum)) => :fixnum
  (dec.quantum-ceiling k added))

(def (exact-tile-quantum-ceiling (k : :fixnum) (added : :fixnum)) => :fixnum
  (cond
    ((fx= k 3)                    (fxmin added 4))
    ((and (fx>= k 4) (fx<= k 8))  (fxmin added 8))
    ((and (fx>= k 9) (fx<= k 16)) (fxmin added 16))
    (else k)))

(def (%hw-tau-bucket-local (b : :fixnum)) => :fixnum
  (cond ((fx<= b 2) 2)
        ((fx<= b 4) 4)
        ((fx<= b 8) 8)
        (else 16)))

(def (adaptive-quantum-ratio-bps (best-k : :fixnum) (ceil-k : :fixnum)) => :fixnum
  (cond
    ((fx= (%hw-tau-bucket-local best-k) (%hw-tau-bucket-local ceil-k)) 10800)
    ((and (fx= best-k 4) (fx= ceil-k 8)) 11500)
    (else 10800)))

(def (adaptive-quantum-ratio-bps-v2 (best-k : :fixnum) (ceil-k : :fixnum)) => :fixnum
  (dec.adaptive-quantum-ratio-bps best-k ceil-k))

(def (quantum-fill-width
       (best-k : :fixnum)
       (added : :fixnum)
       (tau-best-milli : :fixnum)
       (tau-ceil-milli : :fixnum)
       (el-best-milli : :fixnum)
       (el-ceil-milli : :fixnum)
       (c-obs-milli : :fixnum)
       (quantum-ratio-bps : :fixnum := 10800)) => :fixnum
  (dec.quantum-fill-width
    best-k added tau-best-milli tau-ceil-milli el-best-milli el-ceil-milli c-obs-milli
    quantum-ratio-bps))

(def (tier-aware-quantum-fill-width
       (best-k : :fixnum)
       (added : :fixnum)
       (tau-best-milli : :fixnum)
       (tau-ceil-milli : :fixnum)
       (el-best-milli : :fixnum)
       (el-ceil-milli : :fixnum)
       (c-obs-milli : :fixnum)) => :fixnum
  (let* ((q-ceil    (quantum-ceiling best-k added))
         (ratio-bps (adaptive-quantum-ratio-bps best-k q-ceil)))
    (if (and (fx> q-ceil best-k)
             (<= (* tau-ceil-milli 10000) (* tau-best-milli ratio-bps))
             (> (* el-ceil-milli (+ tau-best-milli c-obs-milli))
                (* el-best-milli (+ tau-ceil-milli c-obs-milli))))
      q-ceil
      (let ((eq-ceil (exact-tile-quantum-ceiling best-k added)))
        (if (and (fx> eq-ceil best-k)
                 (fx< eq-ceil q-ceil)
                 (<= (* tau-ceil-milli 10000) (* tau-best-milli 10800))
                 (> (* el-ceil-milli (+ tau-best-milli c-obs-milli))
                    (* el-best-milli (+ tau-ceil-milli c-obs-milli))))
          eq-ceil
          best-k)))))

