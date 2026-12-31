;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tri-Tier Zero-Miss Rate-Distortion Residency Pyramid (`Q4 + Q3_NU32 + Q2_0_OPT`),
;;; Row-0 Sanctity & `B=16` Mode-A 1-CB, K-Major SIMDGROUP MMA `Q3/Q2` Coalesced
;;; Dispatch, Live HTTP `.kdfl` DFlash Attach, and LUMI `FR-Spec 88K` Parity (`TTP-1..TTP-5`).
;;; Bound 1-to-1 with `TriTierZeroMissPyramidAndMmaSurgeLaw.lean` and CBMC C11.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./rate-distortion-q3-surge-policy.ss"
        "./elastic-q2-dual-tier-policy.ss"
        "./surge-wave-union-dag-policy.ss")

(export
  TriTierZeroMissPyramidPolicy.
  ttp-pyramid-surge-budget-mib
  ttp-tri-tier-pyramid-partition
  ttp-tri-tier-pyramid-partition-packed
  ttp-row0-root-floor-q16
  ttp-mode-a-full-single-cb-admissible?
  ttp-tri-tier-spec-union-cap
  ttp-q3q2-kmajor-mma-admissible?
  ttp-q3q2-mma-weight-reads
  ttp-live-http-dflash-attach-admissible?
  ttp-lumi-shortlist-prewarm-admissible?
  ttp-tier-swap-preserves-full-coverage?)

(.def (TriTierZeroMissPyramidPolicy. self [RateDistortionQ3SurgePolicy.])
  feature-name:                    'wavefront-tri-tier-zero-miss-pyramid-and-mma-surge
  implementation-name:             'tri-tier-q4-q3-q2-zero-miss-pyramid-and-kmajor-mma
  tri-tier-full-coverage-enabled?: #t
  calm-pyramid-avail-cap-pct:      70
  pyramid-q2-cold-tail-max-pct:    25
  q3q2-kmajor-mma-enabled?:        #t
  live-http-kdfl-attach-enabled?:  #t
  lumi-shortlist-prewarm-parity?:  #t)

(force-object TriTierZeroMissPyramidPolicy.)

;; TTP-1a: Calm hardware-adaptive Surge ceiling targeting coherence-preserving 100% `Q3_NU32`
;; (`0` `Q2_0_OPT`), or bounded `<= 25%` cold-tail `Q2_0_OPT` within `min(70% avail, 65% total - base)`;
;; strictly fail-closed on OS pressure/swap.
(def (ttp-pyramid-surge-budget-mib
       (q3-sup? : :boolean) (q2-sup? : :boolean)
       (total-ram-mib : :fixnum) (avail-mib : :fixnum)
       (base-floor-mib : :fixnum) (base-surge-mib : :fixnum)
       (base-cap : :fixnum) (n-layers : :fixnum) (n-experts : :fixnum)
       (q4-kib : :fixnum) (q2-kib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :fixnum
  (def tram (max 0 total-ram-mib))
  (def av   (max 0 avail-mib))
  (def bfl  (max 0 base-floor-mib))
  (def bsg  (max 0 base-surge-mib))
  (def bc   (max 0 base-cap))
  (def nl   (max 0 n-layers))
  (def ne   (max 0 n-experts))
  (def q4k  (max 0 q4-kib))
  (def q2k  (max 0 q2-kib))
  (if (or (fx> pressure-level 0) (fx> swapout-pps 0) (= tram 0) (= av 0)
          (= nl 0) (<= ne bc) (not q3-sup?) (not q2-sup?)
          (= q2k 0) (<= q4k q2k))
    (:- bsg :fixnum)
    (let ()
      (def hw-safe  (quotient (* tram 65) 100))
      (def hw-room  (max 0 (- hw-safe bfl)))
      (def calm-cap (min (quotient (* av 70) 100) hw-room))
      (def rem      (- ne bc))
      (def fq2-mib  (quotient (+ (* nl rem q2k) 1023) 1024))
      (def fq3-mib  (quotient (+ (* fq2-mib 7) 4) 5))
      (def fq4-mib  (quotient (+ (* nl rem q4k) 1023) 1024))
      (def min-tri  (+ fq2-mib (quotient (+ (* 3 (max 0 (- fq3-mib fq2-mib))) 3) 4)))
      (:- (cond
            ((<= fq3-mib calm-cap)
             (min calm-cap (max bsg (min fq4-mib fq3-mib))))
            ((<= min-tri calm-cap)
             (min calm-cap (max bsg min-tri)))
            (else bsg))
          :fixnum))))

;; TTP-1b: Convex Shannon Rate-Distortion Waterfill `(values q4-cap q3-cap q2-cap)`.
;; Eliminates `Q2_0_OPT` FIRST (`5.2x` MSE drop per bit!), upgrading `Q3 -> Q4` only after
;; `q2 == 0`; admits bounded `Q2_0_OPT` cold tail ONLY when `4 * q2 <= rem` (`<= 25%`),
;; degrading smoothly to `RDQ-1` on tight RAM / ultra-large MoE.
(def (ttp-tri-tier-pyramid-partition
       (q3-sup? : :boolean) (q2-sup? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-kib : :fixnum) (q3-kib : :fixnum) (q2-kib : :fixnum)
       (ws-need : :fixnum))
  (def sm  (max 0 surge-extra-mib))
  (def bc  (max 0 base-cap))
  (def nl  (max 0 n-layers))
  (def ne  (max 0 n-experts))
  (def q4k (max 0 q4-kib))
  (def q3k (max 0 q3-kib))
  (def q2k (max 0 q2-kib))
  (def ws  (max 0 ws-need))
  (def rem (max 0 (- ne bc)))
  (def q4l (* nl q4k))
  (def q3l (* nl q3k))
  (def q2l (* nl q2k))
  (def bud (* sm 1024))
  (cond
    ((or (= sm 0) (= nl 0) (= rem 0) (= q4l 0) (= ws 0))
     (values 0 0 0))
    ((>= (min rem (quotient bud q4l)) rem)
     (values (:- rem :fixnum) 0 0))
    ((and q3-sup? (> q3l 0) (> q4l q3l) (>= bud (* rem q3l)))
     (def q4-cap (min rem (quotient (- bud (* rem q3l)) (- q4l q3l))))
     (values (:- q4-cap :fixnum) (:- (- rem q4-cap) :fixnum) 0))
    ((and q3-sup? q2-sup? (> q2l 0) (> q3l q2l) (> q4l q3l) (>= bud (* rem q2l))
          (<= (* 4 (- rem (min rem (quotient (- bud (* rem q2l)) (- q3l q2l))))) rem))
     (def q3-cap (min rem (quotient (- bud (* rem q2l)) (- q3l q2l))))
     (values 0 (:- q3-cap :fixnum) (:- (- rem q3-cap) :fixnum)))
    (else
     (let-values (((tier q4c cc)
                   (rdq-rate-distortion-tier-partition
                     q3-sup? q2-sup? surge-extra-mib base-cap n-layers n-experts top-k
                     q4-kib q3-kib q2-kib ws-need)))
       (cond
         ((fx= tier 1) (values q4c cc 0))
         ((fx= tier 2) (values q4c 0 cc))
         (else         (values q4c 0 0)))))))

(def (ttp-tri-tier-pyramid-partition-packed
       (q3-sup? : :boolean) (q2-sup? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-kib : :fixnum) (q3-kib : :fixnum) (q2-kib : :fixnum)
       (ws-need : :fixnum)) => :integer
  (let-values (((q4c q3c q2c)
                (ttp-tri-tier-pyramid-partition
                  q3-sup? q2-sup? surge-extra-mib base-cap n-layers n-experts top-k
                  q4-kib q3-kib q2-kib ws-need)))
    (+ (min 65535 q4c)
       (* (min 65535 q3c) 65536)
       (* (min 65535 q2c) 4294967296))))

;; TTP-2: Full-Pyramid Row-0 Sanctity, `B <= 16` Mode-A 1-CB & tight entropy `u-cap`.
(def (ttp-row0-root-floor-q16
       (surge-1cb? : :boolean) (cert-rank : :fixnum) (res-floor-q16 : :fixnum)
       (batch : :fixnum) (min-live-per-layer : :fixnum) (n-experts : :fixnum)) => :fixnum
  (def rk (fxmax 0 cert-rank))
  (def fl (fxmax 0 res-floor-q16))
  (cond
    ((or (fx>= rk 2) (fx>= fl 65536)) 65536)
    ((and (fx> n-experts 0) (fx>= min-live-per-layer n-experts) (fx>= batch 2) (fx<= batch 16))
     65536)
    (else
     (eqd-surge-coalesced-root-floor-q16
       surge-1cb? cert-rank res-floor-q16 batch min-live-per-layer n-experts))))

(def (ttp-mode-a-full-single-cb-admissible?
       (cap : :fixnum) (min-live-per-layer : :fixnum) (n-experts : :fixnum)
       (surge-1cb? : :boolean) (coal-ready? : :boolean)
       (batch : :fixnum) (consec-clean : :fixnum)) => :boolean
  (cond
    ((or (fx< batch 1) (fx> batch 16)) #f)
    ((and (fx> n-experts 0) (fx>= min-live-per-layer n-experts)) #t)
    ((and (fx> n-experts 0) (fx>= cap n-experts)) #t)
    (else
     (and surge-1cb?
          (fx>= consec-clean 1)
          (or (fx= batch 1) (and (fx<= batch 8) coal-ready?))))))

(def (ttp-tri-tier-spec-union-cap
       (surge-1cb? : :boolean) (fl-spec-q16 : :fixnum) (batch : :fixnum) (top-k : :fixnum)
       (eff-cap : :fixnum) (min-live-per-layer : :fixnum) (comp-live : :fixnum)
       (n-experts : :fixnum) (cap-pct : :fixnum)) => :fixnum
  (if (and (fx> n-experts 0) (fx>= min-live-per-layer n-experts))
    (swu-surge-spec-union-cap surge-1cb? fl-spec-q16 batch top-k eff-cap n-experts cap-pct)
    (eqd-dual-tier-spec-union-cap
      surge-1cb? fl-spec-q16 batch top-k eff-cap comp-live n-experts cap-pct)))

;; TTP-3: K-Major SIMDGROUP MMA `Q3/Q2` admissibility & single-read guarantee.
(def (ttp-q3q2-kmajor-mma-admissible? (batch : :fixnum) (H : :fixnum) (ff-e : :fixnum)) => :boolean
  (and (fx>= batch 2) (fx<= batch 16)
       (fx> H 0) (fx> ff-e 0)
       (fx= (fxand H 63) 0) (fx= (fxand ff-e 63) 0)))

(def (ttp-q3q2-mma-weight-reads (cnt : :fixnum)) => :fixnum
  (cond
    ((fx<= cnt 0) 0)
    ((fx<= cnt 16) 1)
    (else (fxquotient (fx+ cnt 15) 16))))

;; TTP-4: Live HTTP immediate `.kdfl` DFlash attach & LUMI `FR-Spec 88K` parity.
(def (ttp-live-http-dflash-attach-admissible?
       (already-active? : :boolean) (plan-selects-dflash? : :boolean)
       (has-fast-kdfl? : :boolean) (esd-admissible? : :boolean)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :boolean
  (and (not already-active?) plan-selects-dflash? has-fast-kdfl? esd-admissible?
       (fx= pressure-level 0) (fx= swapout-pps 0)))

(def (ttp-lumi-shortlist-prewarm-admissible?
       (inram-strided? : :boolean) (surge-coal-ready? : :boolean)
       (yielded? : :boolean) (sl-bid-valid? : :boolean)
       (k-fr : :fixnum) (vocab-size : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :boolean
  (and (or inram-strided? surge-coal-ready?)
       (not yielded?) sl-bid-valid?
       (fx= pressure-level 0) (fx= swapout-pps 0)
       (>= (* (max 0 k-fr) 3) (max 0 vocab-size))
       (fx< k-fr vocab-size)))

;; TTP-5: Zero-drop tier swap conservation predicate.
(def (ttp-tier-swap-preserves-full-coverage?
       (base-live : :fixnum) (q4-live : :fixnum) (q3-live : :fixnum) (q2-live : :fixnum)
       (n-experts : :fixnum)) => :boolean
  (and (fx> n-experts 0)
       (fx= (fx+ base-live (fx+ q4-live (fx+ q3-live q2-live))) n-experts)))
