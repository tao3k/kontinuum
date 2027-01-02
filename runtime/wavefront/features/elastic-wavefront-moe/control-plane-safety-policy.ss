;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Control-Plane Safety Guards & Smooth Q3/Q2 Cold-Tail Pyramid Tier Policy
;;; (`runtime/wavefront/features/elastic-wavefront-moe/control-plane-safety-policy.ss`).
;;; Bound 1-to-1 with `EdvmControlPlaneSafetyAndRefutationLaw.lean`, live Rust Quint
;;; (`edvm_control_plane_safety.qnt`), and CBMC C11 (`edvm-control-plane-safety-c11`).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./entropy-backoff-sanctity-policy.ss"
        "./rate-distortion-q3-surge-policy.ss")

(export
  ControlPlaneSafetyPolicy.
  smooth-pyramid-tier-budget-mib
  smooth-pyramid-tier-full-coverage?
  smooth-pyramid-tier-partition
  smooth-pyramid-tier-partition-packed
  runner-asym-bkl-attach-admissible?
  dflash-cooldown-skip-increment-admissible?
  q2-slab-mutation-guard-packed
  dflash-shortlist-tau-prior-active?
  slab-cert-kind-and-floor->rank)

(.def (ControlPlaneSafetyPolicy. self [EntropyBackoffSanctityPolicy.])
  feature-name:                    'wavefront-control-plane-safety-and-smooth-pyramid-tier
  implementation-name:             'control-plane-floor-sanctity-bijection-and-smooth-q3q2-tier
  caller-cert-floor-guarded?:      #t
  cooldown-canary-sanctity?:       #t
  zero-miss-governance-parity?:    #t
  q2-slab-bijection-guarded?:      #t
  shortlist-aware-tau-priors?:     #t
  custom-floor-cert-rank-coherent?: #t
  smooth-q2-cold-tail-max-pct:     50)

(force-object ControlPlaneSafetyPolicy.)

;; Smooth Q3/Q2 full-coverage pyramid surge budget: preserves 100% Q3_NU32 priority,
;; then <= 25% cold-tail Q2_0_OPT, then smooth <= 50% cold-tail Q2_0_OPT under calm
;; multitasking RAM dips, and fails closed strictly to `base-surge-mib` under OS
;; pressure/swap or Over-RAM MoE workloads where `min-tri50 > calm-cap`.
(def (smooth-pyramid-tier-budget-mib
       (q3-sup? : :boolean) (q2-sup? : :boolean)
       (total-ram-mib : :fixnum) (avail-mib : :fixnum)
       (base-floor-mib : :fixnum) (base-surge-mib : :fixnum)
       (base-cap : :fixnum) (n-layers : :fixnum) (n-experts : :fixnum)
       (q4-kib : :fixnum) (q2-kib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :fixnum
  (let* ((tram (max 0 total-ram-mib))
         (av   (max 0 avail-mib))
         (bfl  (max 0 base-floor-mib))
         (bsg  (max 0 base-surge-mib))
         (bc   (max 0 base-cap))
         (nl   (max 0 n-layers))
         (ne   (max 0 n-experts))
         (q4k  (max 0 q4-kib))
         (q2k  (max 0 q2-kib)))
    (if (or (fx> pressure-level 0) (fx> swapout-pps 0) (= tram 0) (= av 0)
            (= nl 0) (<= ne bc) (not q3-sup?) (not q2-sup?)
            (= q2k 0) (<= q4k q2k))
      (:- bsg :fixnum)
      (let* ((hw-safe   (quotient (* tram 65) 100))
             (hw-room   (max 0 (- hw-safe bfl)))
             (calm-cap  (min (quotient (* av 70) 100) hw-room))
             (rem       (- ne bc))
             (fq2-mib   (quotient (+ (* nl rem q2k) 1023) 1024))
             (fq3-mib   (quotient (+ (* fq2-mib 7) 4) 5))
             (fq4-mib   (quotient (+ (* nl rem q4k) 1023) 1024))
             (min-tri25 (+ fq2-mib (quotient (+ (* 3 (max 0 (- fq3-mib fq2-mib))) 3) 4)))
             (min-tri50 (+ fq2-mib (quotient (+ (max 0 (- fq3-mib fq2-mib)) 1) 2))))
        (:- (cond
              ((<= fq3-mib calm-cap)
               (min calm-cap (max bsg (min fq4-mib fq3-mib))))
              ((<= min-tri25 calm-cap)
               (min calm-cap (max bsg min-tri25)))
              ((<= min-tri50 calm-cap)
               (min calm-cap (max bsg min-tri50)))
              (else bsg))
            :fixnum)))))

;; Full-coverage admissibility predicate coherent with `smooth-pyramid-tier-partition`
;; (`100%` Q3_NU32 or `Q3_NU32 + Q2_0_OPT` with `2 * q2-cap <= rem`).
(def (smooth-pyramid-tier-full-coverage?
       (q3-sup? : :boolean) (q2-sup? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum)
       (q3-kib : :fixnum) (q2-kib : :fixnum)) => :boolean
  (let* ((sm  (max 0 surge-extra-mib))
         (bc  (max 0 base-cap))
         (nl  (max 0 n-layers))
         (ne  (max 0 n-experts))
         (q3k (max 0 q3-kib))
         (q2k (max 0 q2-kib))
         (rem (max 0 (- ne bc)))
         (bud (* sm 1024))
         (q3l (* nl q3k))
         (q2l (* nl q2k)))
    (cond
      ((or (not q3-sup?) (= nl 0) (= rem 0) (= q3l 0)) #f)
      ((>= bud (* rem q3l)) #t)
      ((and q2-sup? (> q2l 0) (> q3l q2l) (>= bud (* rem q2l)))
       (let* ((q3-cap (min rem (quotient (- bud (* rem q2l)) (- q3l q2l))))
              (q2-cap (- rem q3-cap)))
         (<= (* 2 q2-cap) rem)))
      (else #f))))

;; Convex Shannon rate-distortion waterfill partition `(values q4-cap q3-cap q2-cap)`:
;; upgrades Q2 -> Q3 first, then Q3 -> Q4; admits smooth <= 50% coldest-tail Q2_0_OPT
;; when `2 * q2-cap <= rem`, degrading cleanly to partial `RDQ` tiering on Over-RAM.
(def (smooth-pyramid-tier-partition
       (q3-sup? : :boolean) (q2-sup? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-kib : :fixnum) (q3-kib : :fixnum) (q2-kib : :fixnum)
       (ws-need : :fixnum))
  (let* ((sm  (max 0 surge-extra-mib))
         (bc  (max 0 base-cap))
         (nl  (max 0 n-layers))
         (ne  (max 0 n-experts))
         (q4k (max 0 q4-kib))
         (q3k (max 0 q3-kib))
         (q2k (max 0 q2-kib))
         (ws  (max 0 ws-need))
         (rem (max 0 (- ne bc)))
         (q4l (* nl q4k))
         (q3l (* nl q3k))
         (q2l (* nl q2k))
         (bud (* sm 1024)))
    (cond
      ((or (= sm 0) (= nl 0) (= rem 0) (= q4l 0) (= ws 0))
       (values 0 0 0))
      ((>= (min rem (quotient bud q4l)) rem)
       (values (:- rem :fixnum) 0 0))
      ((and q3-sup? (> q3l 0) (> q4l q3l) (>= bud (* rem q3l)))
       (let ((q4-cap (min rem (quotient (- bud (* rem q3l)) (- q4l q3l)))))
         (values (:- q4-cap :fixnum) (:- (- rem q4-cap) :fixnum) 0)))
      ((and q3-sup? q2-sup? (> q2l 0) (> q3l q2l) (> q4l q3l) (>= bud (* rem q2l))
            (<= (* 2 (- rem (min rem (quotient (- bud (* rem q2l)) (- q3l q2l))))) rem))
       (let ((q3-cap (min rem (quotient (- bud (* rem q2l)) (- q3l q2l)))))
         (values 0 (:- q3-cap :fixnum) (:- (- rem q3-cap) :fixnum))))
      (else
       (let-values (((tier q4c cc)
                     (rdq-rate-distortion-tier-partition
                       q3-sup? q2-sup? sm bc nl ne top-k q4k q3k q2k ws)))
         (cond
           ((fx= tier 1) (values q4c cc 0))
           ((fx= tier 2) (values q4c 0 cc))
           (else (values q4c 0 0))))))))

(def (smooth-pyramid-tier-partition-packed
       (q3-sup? : :boolean) (q2-sup? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-kib : :fixnum) (q3-kib : :fixnum) (q2-kib : :fixnum)
       (ws-need : :fixnum)) => :integer
  (let-values (((q4c q3c q2c)
                (smooth-pyramid-tier-partition
                  q3-sup? q2-sup? surge-extra-mib base-cap n-layers n-experts top-k
                  q4-kib q3-kib q2-kib ws-need)))
    (+ (min 65535 q4c)
       (* (min 65535 q3c) 65536)
       (* (min 65535 q2c) 4294967296))))

;; Caller certificate-floor preservation guard for `wave-session-runner.ss`.
(def (runner-asym-bkl-attach-admissible?
       (has-custom-cert? : :boolean)
       (exact-lossless? : :boolean)
       (has-driver? : :boolean)
       (dflash-ready? : :boolean)
       (topology-ready? : :boolean)
       (caller-floor-rank : :fixnum)) => :boolean
  (and (not has-custom-cert?)
       (not exact-lossless?)
       has-driver?
       dflash-ready?
       topology-ready?
       (fx< (fxmax 0 caller-floor-rank) 2)))

;; Cooldown-tick epistemic canary sanctity guard for `dflash-block-drafter.ss`.
(def (dflash-cooldown-skip-increment-admissible?
       (had-veto-cd? : :boolean)
       (had-cd? : :boolean)
       (res-zm? : :boolean)
       (overram-pre-ok? : :boolean)
       (res-pre-ok? : :boolean)
       (veto-cd-after : :fixnum)
       (cd-after : :fixnum)) => :boolean
  (and (not had-veto-cd?)
       (not had-cd?)
       (fx= (fxmax 0 veto-cd-after) 0)
       (fx= (fxmax 0 cd-after) 0)
       (if res-zm? (not res-pre-ok?) (not overram-pre-ok?))))

;; Quantized surge-slab mutation guard for `lumi-nocache-slab-q2.ss` and
;; `lumi-nocache-slab-surge.ss`:
;; bit 0 (`1`) = must evict prior distinct slot before publish;
;; bit 1 (`2`) = must invoke fail-closed GPU unbind on requant failure when not in Q4 surge.
(def (q2-slab-mutation-guard-packed
       (has-prev? : :boolean)
       (prev-slot : :fixnum)
       (dst-slot : :fixnum)
       (q2-cap : :fixnum)
       (requant-ok? : :boolean)
       (in-q4-surge? : :boolean)) => :fixnum
  (let* ((p (fxmax 0 prev-slot))
         (d (fxmax 0 dst-slot))
         (c (fxmax 0 q2-cap))
         (evict-prior (if (and has-prev? (fx< p c) (not (fx= p d))) 1 0))
         (unbind-fail (if (and (not requant-ok?) (not in-q4-surge?)) 2 0)))
    (fx+ evict-prior unbind-fail)))

;; Shortlist-aware resident `tau(B)` prior activation predicate for DFlash:
;; enables shortlist-calibrated `(tau4 = 1.84, tau8 = 2.00, tau16 = 2.45)` priors
;; strictly on non-`ZeroUlpExact` lanes (`0 <= lane < 2`) when target FR-Spec shortlist
;; is active (`vocab > 65536`, `16384 <= k-fr < vocab`), while keeping `ZeroUlpExact`
;; (`lane >= 2`) and small-vocab models strictly `#f`.
(def (dflash-shortlist-tau-prior-active?
       (lane : :fixnum)
       (sl-buf-valid? : :boolean)
       (k-fr : :fixnum)
       (vocab-size : :fixnum)) => :boolean
  (and (fx>= lane 0)
       (fx< lane 2)
       sl-buf-valid?
       (fx> vocab-size 65536)
       (fx>= k-fr 16384)
       (fx< k-fr vocab-size)))

;; Coherent certificate-kind and mass-floor rank resolution:
;; resolves `'custom-q16` floors `< 65536` into `0` (`BoundedKl`) or `1` (`ArgmaxInvariant`)
;; instead of misclassifying them as `2` (`ZeroUlpExact`), while remaining strictly
;; fail-closed (`2`) for `'zero-ulp-exact`, unknown symbols, or `floor-q16 >= 65536`.
(def (slab-cert-kind-and-floor->rank
       (cert-kind : :symbol)
       (floor-q16 : :fixnum)) => :fixnum
  (cond
    ((or (eq? cert-kind 'zero-ulp-exact) (fx>= floor-q16 65536)) 2)
    ((eq? cert-kind 'bounded-kl) 0)
    ((eq? cert-kind 'argmax-invariant) 1)
    ((eq? cert-kind 'custom-q16) (if (fx>= floor-q16 52429) 1 0))
    (else 2)))
