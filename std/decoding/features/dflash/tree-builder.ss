;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 `Std.Decoding` DFlash Top-2 Probability-Ranked Multi-Branch
;;; Tree Builder, Fréchet-Coupled Survival, Decoupled Calibration, Hardware-
;;; Quantum Dark-Slot Filling, Hybrid Aux Grafting, & Spine-Tip Extension
;;; (`std/decoding/features/dflash/tree-builder.ss`).
;;;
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
  +frechet-cal-q16-max+
  +cal-b2-q16-init+
  +cal-b2-q16-max+
  effective-cal-q16-cap
  width-aware-cal-q16-cap
  decoupled-cal-select
  update-decoupled-b2-cal-q16
  update-decoupled-frechet-cal-q16
  frechet-coupled-step
  (struct-out tree-scratch)
  create-tree-scratch
  tree-scratch-admissible?
  build-entropy-tree!
  hybrid-tree-target-cap
  graft-aux-branch!
  find-primary-spine-tip
  extend-spine-with-aux!)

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

;; Reusable zero-allocation session scratch for `build-entropy-tree!`.
(defstruct tree-scratch
  ((lim-cap   : :fixnum)
   (bd-cap    : :fixnum)
   (cand-toks : :s32vector)
   (cand-pars : :s32vector)
   (pi-sp     : :f64vector)
   (sp-idx    : :s32vector)
   (sp-used   : :u8vector)
   (fk-used   : :u8vector)
   (node-el   : :f64vector)
   (node-br   : :s32vector)
   (last-core-n  : :fixnum)
   (last-core-br : :fixnum)
   (last-core-el : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/decoding/features/dflash#tree-scratch)

(def (create-tree-scratch (lim-cap : :fixnum := 32) (bd-cap : :fixnum := 32)) => tree-scratch
  (let ((lc (fxmax 2 lim-cap))
        (bc (fxmax 2 bd-cap)))
    (make-tree-scratch
      lc bc
      (make-s32vector lc 0)
      (make-s32vector lc -1)
      (make-f64vector bc 1.0)
      (make-s32vector bc -1)
      (make-u8vector bc 0)
      (make-u8vector bc 0)
      (make-f64vector lc 1.0)
      (make-s32vector lc 0)
      1 0 1.0)))

(def (tree-scratch-admissible? (sc-opt : :t) (req-lim : :fixnum) (req-bd : :fixnum)) => :boolean
  (and (tree-scratch? sc-opt)
       (fx> req-lim 0)
       (fx> req-bd 0)
       (fx>= (tree-scratch-lim-cap sc-opt) req-lim)
       (fx>= (tree-scratch-bd-cap sc-opt) req-bd)))

;; Optimal Top-2 Probability-Ranked Multi-Branch Tree Builder.
(def (build-entropy-tree! (anchor-tok : :fixnum)
                          (host-toks : :u32vector)
                          (host-meta : :f32vector)
                          (bd : :fixnum)
                          (out-toks : :s32vector)
                          (out-pars : :s32vector)
                          (cap : :fixnum)
                          (obs-ms : :flonum)
                          (t1-ms : :flonum)
                          (tau-fn : :procedure)
                          (allow-branch? : :boolean := #t)
                          (force-unthrottled? : :boolean := #f)
                          (eps : :flonum := 0.03)
                          (max-obs-frac : :flonum := 0.25)
                          (cal-scale : :flonum := 1.0)
                          (diff-cal-q16 : :fixnum := 65536)
                          (cold-budget-fn #f)
                          (sunk-cost-post-diff? : :boolean := #t)
                          (scratch-opt #f)
                          (emp-p : :flonum := 0.0)
                          (diff-cal-b2-q16 : :fixnum := -1)
                          (is-moe? : :boolean := #f))
  (let* ((lim   (fxmax 1 (fxmin cap (fxmin (s32vector-length out-toks)
                                           (s32vector-length out-pars)))))
         (t1    (flmax 0.5 t1-ms))
         (c-obs (fl/ (flmax 0.0 obs-ms) t1))
         (eff-b2-cal (if (fx>= diff-cal-b2-q16 +cal-q16-min+)
                       diff-cal-b2-q16
                       diff-cal-q16)))
    (if (or (fx<= lim 1) (fx<= bd 1)
            (and (not force-unthrottled?) (not sunk-cost-post-diff?) (fl> c-obs max-obs-frac)))
      (values 1 0 1.0)
      (let* ((use-sc?   (tree-scratch-admissible? scratch-opt lim bd))
             (cand-toks (if use-sc? (tree-scratch-cand-toks scratch-opt) (make-s32vector lim 0)))
             (cand-pars (if use-sc? (tree-scratch-cand-pars scratch-opt) (make-s32vector lim -1)))
             (pi-sp     (if use-sc? (tree-scratch-pi-sp scratch-opt)     (make-f64vector bd 1.0)))
             (sp-idx    (if use-sc? (tree-scratch-sp-idx scratch-opt)    (make-s32vector bd -1)))
             (sp-used   (if use-sc? (tree-scratch-sp-used scratch-opt)   (make-u8vector bd 0)))
             (fk-used   (if use-sc? (tree-scratch-fk-used scratch-opt)   (make-u8vector bd 0)))
             (node-el   (if use-sc? (tree-scratch-node-el scratch-opt)   (make-f64vector lim 1.0)))
             (node-br   (if use-sc? (tree-scratch-node-br scratch-opt)   (make-s32vector lim 0))))
        (when use-sc?
          (set! (tree-scratch-last-core-n scratch-opt) 1)
          (set! (tree-scratch-last-core-br scratch-opt) 0)
          (set! (tree-scratch-last-core-el scratch-opt) 1.0)
          (do ((i 0 (fx+ i 1))) ((fx>= i lim))
            (s32vector-set! cand-toks i 0)
            (s32vector-set! cand-pars i -1)
            (f64vector-set! node-el i 1.0)
            (s32vector-set! node-br i 0))
          (do ((r 0 (fx+ r 1))) ((fx>= r bd))
            (f64vector-set! pi-sp r 1.0)
            (s32vector-set! sp-idx r -1)
            (u8vector-set! sp-used r 0)
            (u8vector-set! fk-used r 0)))
        (s32vector-set! cand-toks 0 anchor-tok)
        (s32vector-set! cand-pars 0 -1)
        (s32vector-set! sp-idx 0 0)
        (u8vector-set! sp-used 0 1)
        (do ((r 1 (fx+ r 1))) ((fx>= r bd))
          (let* ((p0   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta (fx* r 4)))))
                 (prev (f64vector-ref pi-sp (fx- r 1)))
                 (nxt  (if (fl> emp-p 0.0)
                         (frechet-coupled-step prev p0 emp-p)
                         (fl* prev p0))))
            (f64vector-set! pi-sp r nxt)))
        (let* ((p0-1-m    (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta 4))) 1000.0))))
               (max-forks (moe-aware-max-forks p0-1-m allow-branch? is-moe?))
               (p1-floor  (moe-aware-fork-prob-floor p0-1-m allow-branch? is-moe?))
               (added 1) (cum-el 1.0) (br-acc 0))
          (let build ((step 1))
            (when (fx< added lim)
              (let ((best-prob -1.0) (best-kind 0) (best-r -1) (best-par -1) (best-tok -1))
                (do ((r 1 (fx+ r 1))) ((fx>= r bd))
                  (let ((pidx (s32vector-ref sp-idx (fx- r 1))))
                    (when (fx>= pidx 0)
                      (let ((t0 (u32vector-ref host-toks (fx* r 2)))
                            (t1k (u32vector-ref host-toks (fx+ (fx* r 2) 1)))
                            (p1 (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta (fx+ (fx* r 4) 1))))))
                        (when (fx= (u8vector-ref sp-used r) 0)
                          (let ((pr (f64vector-ref pi-sp r)))
                            (when (fl> pr best-prob)
                              (set! best-prob pr) (set! best-kind 1)
                              (set! best-r r) (set! best-par pidx) (set! best-tok t0))))
                        (when (and allow-branch? (fx< br-acc max-forks) (fx= (u8vector-ref fk-used r) 0)
                                   (not (fx= t1k t0)) (fl>= p1 p1-floor))
                          (let ((pr (fl* (f64vector-ref pi-sp (fx- r 1)) p1)))
                            (when (fl> pr best-prob)
                              (set! best-prob pr) (set! best-kind 2)
                              (set! best-r r) (set! best-par pidx) (set! best-tok t1k))))))))
                (when (and (fx> best-kind 0) (fl> best-prob 0.0) (fx>= best-tok 0))
                  (let ((dup? (let dlp ((i (fx+ best-par 1)))
                                (cond ((fx>= i added) #f)
                                      ((and (fx= (s32vector-ref cand-pars i) best-par)
                                            (fx= (s32vector-ref cand-toks i) best-tok)) #t)
                                      (else (dlp (fx+ i 1)))))))
                    (if (or dup?
                            (and (procedure? cold-budget-fn)
                                 (not (cold-budget-fn best-r (fx= best-kind 2) best-prob))))
                      (if (fx= best-kind 1)
                        (u8vector-set! sp-used best-r 1)
                        (u8vector-set! fk-used best-r 1))
                      (begin
                        (s32vector-set! cand-toks added best-tok)
                        (s32vector-set! cand-pars added best-par)
                        (if (fx= best-kind 1)
                          (begin
                            (u8vector-set! sp-used best-r 1)
                            (s32vector-set! sp-idx best-r added))
                          (begin
                            (u8vector-set! fk-used best-r 1)
                            (set! br-acc (fx+ br-acc 1))))
                        (set! cum-el (fl+ cum-el best-prob))
                        (f64vector-set! node-el added cum-el)
                        (s32vector-set! node-br added br-acc)
                        (set! added (fx+ added 1))))
                    (build (fx+ step 1)))))))
          (let-values (((res-n res-br res-el)
                        (if force-unthrottled?
                          (values added (s32vector-ref node-br (fx- added 1))
                                  (f64vector-ref node-el (fx- added 1)))
                          (let* ((min-g   (if sunk-cost-post-diff?
                                            (fl/ (fl+ 1.0 eps) (fl+ 1.0 (flmax 0.0 c-obs)))
                                            (fl+ 1.0 eps)))
                                 (el2-lin (if (fx>= added 2)
                                            (linear-cal-el (f64vector-ref node-el 1) cal-scale)
                                            1.0)))
                            (let lp ((ks '(2 3 4 5 6 7 8 10 12 16))
                                     (best-k 1) (best-g min-g) (best-el 1.0) (best-br 0))
                              (if (null? ks)
                                (begin
                                  (when use-sc?
                                    (set! (tree-scratch-last-core-n scratch-opt) best-k)
                                    (set! (tree-scratch-last-core-br scratch-opt) best-br)
                                    (set! (tree-scratch-last-core-el scratch-opt) best-el))
                                  (let* ((m8-lim (fxmin added 8))
                                         (m8-k   (if (and (fx>= best-k 3) (fx< best-k m8-lim))
                                                   (let ((tb-m (inexact->exact (round (fl* (flmax 1.0 (:- (tau-fn best-k) :flonum)) 1000.0))))
                                                         (t8-m (inexact->exact (round (fl* (flmax 1.0 (:- (tau-fn m8-lim) :flonum)) 1000.0)))))
                                                     (dec.core-calibrated-m8-fill-width best-k added tb-m t8-m))
                                                   best-k)))
                                    (if (fx> m8-k best-k)
                                      (values m8-k (s32vector-ref node-br (fx- m8-k 1)) (f64vector-ref node-el (fx- m8-k 1)))
                                      (let ((q-ceil (quantum-ceiling best-k added)))
                                        (if (and (fx>= best-k 3) (fx> q-ceil best-k) (fx<= q-ceil added))
                                          (let* ((p1-m   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta 4))))
                                                 (el-b   (telescoping-calibrated-el el2-lin (linear-cal-el best-el cal-scale) p1-m best-k emp-p eff-b2-cal diff-cal-q16))
                                                 (el-cr  (f64vector-ref node-el (fx- q-ceil 1)))
                                                 (el-c   (telescoping-calibrated-el el2-lin (linear-cal-el el-cr cal-scale) p1-m q-ceil emp-p eff-b2-cal diff-cal-q16))
                                                 (tau-b  (flmax 1.0 (:- (tau-fn best-k) :flonum)))
                                                 (tau-c  (flmax 1.0 (:- (tau-fn q-ceil) :flonum)))
                                                 (rbps   (adaptive-quantum-ratio-bps-v2 best-k q-ceil))
                                                 (fk     (quantum-fill-width
                                                           best-k added
                                                           (inexact->exact (round (fl* tau-b 1000.0)))
                                                           (inexact->exact (round (fl* tau-c 1000.0)))
                                                           (inexact->exact (round (fl* el-b 1000.0)))
                                                           (inexact->exact (round (fl* el-c 1000.0)))
                                                           (inexact->exact (round (fl* (flmax 0.0 c-obs) 1000.0)))
                                                           rbps)))
                                            (if (fx= fk q-ceil)
                                              (values q-ceil (s32vector-ref node-br (fx- q-ceil 1)) el-cr)
                                              (let ((eq-ceil (exact-tile-quantum-ceiling best-k added)))
                                                (if (and (fx> eq-ceil best-k) (fx< eq-ceil q-ceil) (fx<= eq-ceil added))
                                                  (let* ((el-er (f64vector-ref node-el (fx- eq-ceil 1)))
                                                         (el-e  (telescoping-calibrated-el el2-lin (linear-cal-el el-er cal-scale) p1-m eq-ceil emp-p eff-b2-cal diff-cal-q16))
                                                         (tau-e (flmax 1.0 (:- (tau-fn eq-ceil) :flonum))))
                                                    (if (and (fl<= tau-e (fl* tau-b 1.08))
                                                             (fl> (fl* el-e (fl+ tau-b (flmax 0.0 c-obs)))
                                                                  (fl* el-b (fl+ tau-e (flmax 0.0 c-obs)))))
                                                      (values eq-ceil (s32vector-ref node-br (fx- eq-ceil 1)) el-er)
                                                      (values best-k best-br best-el)))
                                                  (values best-k best-br best-el)))))
                                          (values best-k best-br best-el))))))
                                (let ((k (:- (car ks) :fixnum)))
                                  (if (or (fx<= k 1) (fx> k added))
                                    (lp (cdr ks) best-k best-g best-el best-br)
                                    (let* ((el-raw (f64vector-ref node-el (fx- k 1)))
                                           (p1-m   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta 4))))
                                           (el-lin (linear-cal-el el-raw cal-scale))
                                           (el-k   (telescoping-calibrated-el el2-lin el-lin p1-m k emp-p eff-b2-cal diff-cal-q16))
                                           (br-k   (s32vector-ref node-br (fx- k 1)))
                                           (tau-b  (flmax 1.0 (:- (tau-fn k) :flonum)))
                                           (gain   (fl/ el-k (fl+ tau-b c-obs)))
                                           (adm?   (if sunk-cost-post-diff?
                                                     (sunk-cost-width-admissible? el-k tau-b c-obs eps (flmax 1.50 max-obs-frac))
                                                     (width-admissible? el-k tau-b c-obs eps max-obs-frac))))
                                      (if (and adm? (fl> gain best-g))
                                        (lp (cdr ks) k gain el-raw br-k)
                                        (lp (cdr ks) best-k best-g best-el best-br)))))))))))
            (when (rejected-draft-commits-buffer? res-n)
              (do ((i 0 (fx+ i 1))) ((fx>= i res-n))
                (s32vector-set! out-toks i (s32vector-ref cand-toks i))
                (s32vector-set! out-pars i (s32vector-ref cand-pars i))))
            (values res-n res-br res-el)))))))

;; Zero-Cost Dark-Slot Hybrid Tree Target Cap.
(def (hybrid-tree-target-cap
       (df-n : :fixnum)
       (aux-draft-len : :fixnum)
       (cap : :fixnum)) => :fixnum
  (let ((c (fxmax 1 cap))
        (d (fxmax 1 df-n)))
    (cond
      ((or (fx<= aux-draft-len 0) (fx<= c 1)) (fxmin d c))
      ((fx<= d 1) (fxmin c (fx+ 1 aux-draft-len)))
      ((and (fx<= d 4) (fx>= aux-draft-len 3) (fx>= c 8)) (fxmin c 8))
      (else
       (let ((tile-ceil (cond ((fx= d 2) 2)
                              ((fx<= d 4) 4)
                              ((fx<= d 8) 8)
                              (else 16))))
         (fxmin c (fxmax d tile-ceil)))))))

;; Topological Zero-Cost Hybrid Tree Union (`T_out = T_df U C_aux`).
(def (graft-aux-branch!
       (out-toks : :s32vector)
       (out-pars : :s32vector)
       (df-n : :fixnum)
       (df-br : :fixnum)
       (aux-toks : :s32vector)
       (aux-pars : :s32vector)
       (aux-n : :fixnum)
       (cap : :fixnum))
  (let* ((buf-lim  (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))
         (eff-cap  (fxmin cap buf-lim))
         (aux-dlen (fxmax 0 (fx- aux-n 1)))
         (tgt-cap  (hybrid-tree-target-cap df-n aux-dlen eff-cap)))
    (if (or (fx<= aux-n 1) (fx<= df-n 0) (fx>= df-n tgt-cap))
      (values df-n df-br 0)
      (let* ((a-lim   (fxmin aux-n (fxmin (s32vector-length aux-toks) (s32vector-length aux-pars))))
             (idx-map (make-s32vector a-lim -1))
             (cur-n   df-n)
             (cur-br  df-br)
             (grafted 0))
        (s32vector-set! idx-map 0 0)
        (let lp ((i 1))
          (if (or (fx>= i a-lim) (fx>= cur-n tgt-cap))
            (values cur-n cur-br grafted)
            (let* ((ap  (s32vector-ref aux-pars i))
                   (mp  (if (and (fx>= ap 0) (fx< ap i)) (s32vector-ref idx-map ap) -1))
                   (tok (s32vector-ref aux-toks i)))
              (if (or (fx< mp 0) (fx>= mp cur-n) (fx< tok 0))
                (lp (fx+ i 1))
                (let ((existing (let find ((j (fx+ mp 1)))
                                  (cond ((fx>= j cur-n) -1)
                                        ((and (fx= (s32vector-ref out-pars j) mp)
                                              (fx= (s32vector-ref out-toks j) tok))
                                         j)
                                        (else (find (fx+ j 1)))))))
                  (if (fx>= existing 0)
                    (begin
                      (s32vector-set! idx-map i existing)
                      (lp (fx+ i 1)))
                    (let ((has-child? (let hc ((j (fx+ mp 1)))
                                        (cond ((fx>= j cur-n) #f)
                                              ((fx= (s32vector-ref out-pars j) mp) #t)
                                              (else (hc (fx+ j 1)))))))
                      (s32vector-set! out-toks cur-n tok)
                      (s32vector-set! out-pars cur-n mp)
                      (s32vector-set! idx-map i cur-n)
                      (set! cur-n (fx+ cur-n 1))
                      (set! grafted (fx+ grafted 1))
                      (when has-child? (set! cur-br (fx+ cur-br 1)))
                      (lp (fx+ i 1)))))))))))))

;; Find deepest primary-spine tip node `(tip-idx, prev-tok, tip-tok)` in O(dn).
(def (find-primary-spine-tip (out-toks : :s32vector)
                             (out-pars : :s32vector)
                             (dn : :fixnum))
  (let ((lim (fxmin dn (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
    (if (fx<= lim 1)
      (values -1 -1 -1)
      (let ((depths (make-s32vector lim 0))
            (best-i 0)
            (best-d 0))
        (do ((i 1 (fx+ i 1))) ((fx>= i lim))
          (let ((p (s32vector-ref out-pars i)))
            (when (and (fx>= p 0) (fx< p i))
              (let ((d (fx+ 1 (s32vector-ref depths p))))
                (s32vector-set! depths i d)
                (when (fx> d best-d)
                  (set! best-d d)
                  (set! best-i i))))))
        (if (fx<= best-i 0)
          (values -1 -1 -1)
          (let ((par (s32vector-ref out-pars best-i)))
            (values best-i
                    (if (and (fx>= par 0) (fx< par lim)) (s32vector-ref out-toks par) -1)
                    (s32vector-ref out-toks best-i))))))))

;; Zero-GPU Streaming-AST / Suffix Spine-Tip Tail-Extension.
(def (extend-spine-with-aux!
       (out-toks : :s32vector)
       (out-pars : :s32vector)
       (dn : :fixnum)
       (tip-idx : :fixnum)
       (ext-toks : :s32vector)
       (ext-len : :fixnum)
       (match-len : :fixnum)
       (df-cap : :fixnum)
       (tau-base-milli : :fixnum)
       (tau-ext-milli : :fixnum)
       (in-code? : :boolean))
  (let* ((buf-lim (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))
         (eff-cap (fxmin df-cap buf-lim))
         (elen    (fxmin ext-len (s32vector-length ext-toks))))
    (if (not (dec.spine-tip-extension-admissible?
               dn eff-cap tip-idx elen match-len tau-base-milli tau-ext-milli in-code?))
      (values dn 0)
      (let* ((target-n (dec.spine-tip-extended-nodes dn elen eff-cap))
             (to-add   (fxmax 0 (fx- target-n dn)))
             (t0       (if (fx> to-add 0) (s32vector-ref ext-toks 0) -1))
             (dup0?    (and (fx>= t0 0)
                            (let dlp ((j (fx+ tip-idx 1)))
                              (cond ((fx>= j dn) #f)
                                    ((and (fx= (s32vector-ref out-pars j) tip-idx)
                                          (fx= (s32vector-ref out-toks j) t0)) #t)
                                    (else (dlp (fx+ j 1))))))))
        (if (or (fx<= to-add 0) (fx< t0 0) dup0?)
          (values dn 0)
          (let lp ((i 0) (cur-n dn))
            (if (fx>= i to-add)
              (values cur-n (fx- cur-n dn))
              (let ((tk (s32vector-ref ext-toks i)))
                (if (fx< tk 0)
                  (values cur-n (fx- cur-n dn))
                  (begin
                    (s32vector-set! out-toks cur-n tk)
                    (s32vector-set! out-pars cur-n (dec.spine-tip-parent-index dn tip-idx i))
                    (lp (fx+ i 1) (fx+ cur-n 1))))))))))))
