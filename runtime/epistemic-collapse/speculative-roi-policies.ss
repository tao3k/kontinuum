;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO-Parameterized Speculative ROI Policies & Pure Lean-Bound Horizon Laws
;;; (`runtime/epistemic-collapse/speculative-roi-policies.ss`).
;;;
;;; Extracted from `speculative-roi-gate.ss`. Strictly pure, zero stateful mutation.

(import (only-in :clan/poo/object .def))

(export
  SpeculativeRoiPolicyContract
  MtpSpeculativeRoiPolicy.
  OverramMtpSpeculativeRoiPolicy.
  OverramFastExitSpeculativeRoiPolicy.
  OverramSuffixSpeculativeRoiPolicy.
  DflashSpeculativeRoiPolicy.
  InramDflashSpeculativeRoiPolicy.
  SuffixSpeculativeRoiPolicy.
  speculative-roi-policy-valid?
  speculative-roi-catastrophic-loss-fast-exit?
  speculative-roi-oracle-impossible-fast-exit?
  speculative-roi-fast-exit-backoff
  speculative-roi-overram-residency-improved?
  overram-split-ind-warm-residency?
  overram-midturn-residency-canary-wake?
  speculative-roi-turn-boundary-skip-rem
  speculative-roi-cross-drafter-turn-skip
  speculative-roi-gate-renewal-reward-cost
  mtp-censored-passed
  mtp-censored-tested
  shannon-mtp-adaptive-verify-width
  shannon-mtp-adaptive-verify-width-affine
  shannon-mtp-adaptive-verify-width-piecewise
  shannon-mtp-adaptive-verify-width-direct-us
  shannon-mtp-initial-seed-width
  mtp-effective-draft-source
  overram-linear-mtp-aux-graft-admissible?
  overram-linear-spine-tip-extend-count
  overram-split-ind-mtp-turn-admissible?
  overram-split-ind-mtp-active-rollout-floor
  overram-split-ind-effective-rollout-cap
  overram-mtp-roi-policy-kind
  overram-mtp-roi-policy-for)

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
  max-backoff: 64
  probe-waves: 2)

(.def MtpSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10200
  min-backoff: 16
  max-backoff: 64
  probe-waves: 2)

(.def OverramMtpSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10200
  min-backoff: 16
  max-backoff: 128
  probe-waves: 3)

(.def OverramFastExitSpeculativeRoiPolicy.
  min-obs:     2
  margin-bp:   10200
  min-backoff: 64
  max-backoff: 256
  probe-waves: 1)

(.def OverramSuffixSpeculativeRoiPolicy.
  min-obs:     2
  margin-bp:   10300
  min-backoff: 64
  max-backoff: 256
  probe-waves: 1)

(.def DflashSpeculativeRoiPolicy.
  min-obs:     6
  margin-bp:   10300
  min-backoff: 8
  max-backoff: 32
  probe-waves: 4)

(.def InramDflashSpeculativeRoiPolicy.
  min-obs:     8
  margin-bp:   11200
  min-backoff: 4
  max-backoff: 8
  probe-waves: 4)

(.def SuffixSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10300
  min-backoff: 16
  max-backoff: 64
  probe-waves: 2)

(def (speculative-roi-gate-renewal-reward-cost
       (sum-time : :flonum)
       (sum-toks : :flonum)) => :flonum
  (fl/ (flmax 1e-3 sum-time) (flmax 1.0 sum-toks)))

(def (speculative-roi-catastrophic-loss-fast-exit?
       (obs-cnt : :fixnum)
       (min-obs : :fixnum)
       (time-ewma : :flonum)
       (toks-ewma : :flonum)
       (thr-cost : :flonum)
       (probe-waves : :fixnum := 2)) => :boolean
  (and (fx<= probe-waves 2)
       (fx>= obs-cnt 2)
       (fx< obs-cnt min-obs)
       (fl> time-ewma (fl* 1.75 (fl* thr-cost (flmax 1.0 toks-ewma))))))

(def (speculative-roi-oracle-impossible-fast-exit?
       (obs-cnt : :fixnum)
       (min-obs : :fixnum)
       (raw-t : :flonum)
       (w-toks : :flonum)
       (thr-cost : :flonum)
       (proposed-width : :fixnum := 4)
       (transient-miss-burst? : :boolean := #f)) => :boolean
  (let* ((eff-w   (exact->inexact (fxmax 2 proposed-width)))
         (n-bound (flmax eff-w (flmax 1.0 w-toks))))
    (and (not transient-miss-burst?)
         (fx= obs-cnt 1)
         (fx< obs-cnt min-obs)
         (fl> raw-t (fl* n-bound thr-cost)))))

(def (speculative-roi-fast-exit-backoff
       (oracle-impossible? : :boolean)
       (min-backoff : :fixnum)
       (max-backoff : :fixnum)) => :fixnum
  (let* ((lo   (fxmax 1 min-backoff))
         (hi   (fxmax lo max-backoff))
         (mult (if oracle-impossible? 8 2)))
    (fxmin hi (fxmax lo (fx* lo mult)))))

(def (speculative-roi-overram-residency-improved?
       (live-hot : :fixnum)
       (n-experts : :fixnum)
       (exact-min-pct : :fixnum := 75)) => :boolean
  (and (fx> n-experts 0)
       (fx>= (fx* (fxmax 0 live-hot) 100)
             (fx* n-experts (fxmax 1 exact-min-pct)))))

(def (overram-split-ind-warm-residency?
       (hot0 : :fixnum)
       (cap : :fixnum)
       (n-experts : :fixnum)) => :boolean
  (let ((h (fxmax 0 hot0)))
    (and (fx> n-experts 0)
         (fx> cap 0)
         (or (fx>= (fx* h 100) (fx* n-experts 30))
             (and (fx>= (fx* cap 100) (fx* n-experts 28))
                  (fx>= (fx* h 100) (fx* n-experts 20))))
         (fx>= (fx* h 100) (fx* cap 50)))))

(def (overram-midturn-residency-canary-wake?
       (over-ram? : :boolean)
       (split-ind-ready? : :boolean)
       (in-cooldown? : :boolean)
       (wake-used? : :boolean)
       (turn-start-hot0 : :fixnum)
       (live-hot0 : :fixnum)
       (cap : :fixnum)
       (n-experts : :fixnum)) => :boolean
  (let ((ts (fxmax 0 turn-start-hot0))
        (lv (fxmax 0 live-hot0)))
    (and over-ram?
         split-ind-ready?
         in-cooldown?
         (not wake-used?)
         (overram-split-ind-warm-residency? lv cap n-experts)
         (or (not (overram-split-ind-warm-residency? ts cap n-experts))
             (and (fx>= lv ts)
                  (fx>= (fx* (fx- lv ts) 100) (fx* n-experts 10)))))))

(def (speculative-roi-turn-boundary-skip-rem
       (over-ram? : :boolean)
       (residency-improved? : :boolean)
       (skip-rem : :fixnum)
       (min-backoff : :fixnum)
       (max-backoff : :fixnum)) => :fixnum
  (if (and over-ram? (not residency-improved?))
    (let* ((lo (fxmax 1 min-backoff))
           (hi (fxmax lo max-backoff)))
      (fxmin hi (fxmax lo skip-rem)))
    0))

(def (speculative-roi-cross-drafter-turn-skip
       (over-ram? : :boolean)
       (residency-improved? : :boolean)
       (mtp-skip : :fixnum)
       (sx-skip : :fixnum)
       (min-backoff : :fixnum)
       (max-backoff : :fixnum)) => :fixnum
  (speculative-roi-turn-boundary-skip-rem
    over-ram? residency-improved? (fxmax mtp-skip sx-skip) min-backoff max-backoff))

(def (mtp-censored-passed (dr : :fixnum) (n-acc : :fixnum)) => :fixnum
  (fxmin (fxmax 0 dr) (fxmax 0 (fx- n-acc 1))))

(def (mtp-censored-tested (dr : :fixnum) (n-acc : :fixnum)) => :fixnum
  (fxmin (fxmax 0 dr) (fxmax 1 n-acc)))

(def (shannon-mtp-adaptive-verify-width
       (p-bp : :fixnum)
       (delta-bp : :fixnum)
       (hw-cap : :fixnum)
       (max-rollout : :fixnum)) => :fixnum
  (let* ((eff-hw (fxmax 1 hw-cap))
         (max-w  (fxmin (fxmax 0 max-rollout) (fx- eff-hw 1)))
         (eff-p  (fxmax 0 (fxmin 10000 p-bp)))
         (eff-d  (fxmax 0 delta-bp)))
    (let lp ((rem max-w) (acc 0) (e-prev 10000) (c-prev 10000) (p-cur eff-p))
      (if (fx<= rem 0)
        (fx+ 1 acc)
        (if (> (* p-cur c-prev) (* eff-d e-prev))
          (lp (fx- rem 1)
              (fx+ acc 1)
              (fx+ e-prev p-cur)
              (fx+ c-prev eff-d)
              (fxquotient (fx* p-cur eff-p) 10000))
          (fx+ 1 acc))))))

(def (shannon-mtp-adaptive-verify-width-affine
       (p-bp : :fixnum)
       (entry-bp : :fixnum)
       (marg-bp : :fixnum)
       (hw-cap : :fixnum)
       (max-rollout : :fixnum)) => :fixnum
  (let* ((eff-hw (fxmax 1 hw-cap))
         (max-w  (fxmin (fxmax 0 max-rollout) (fx- eff-hw 1)))
         (eff-p  (fxmax 0 (fxmin 10000 p-bp)))
         (eff-e  (fxmax 0 entry-bp))
         (eff-m  (fxmax 0 marg-bp)))
    (if (fx<= max-w 0)
      1
      (let ((e1 (fx+ 10000 eff-p))
            (c1 (fx+ 10000 (fx+ eff-e eff-m)))
            (p2 (fxquotient (fx* eff-p eff-p) 10000)))
        (let lp ((rem (fx- max-w 1)) (acc 1) (e-prev e1) (c-prev c1) (p-cur p2))
          (if (fx<= rem 0)
            (if (fx> e-prev c-prev) (fx+ 1 acc) 1)
            (if (> (* p-cur c-prev) (* eff-m e-prev))
              (lp (fx- rem 1)
                  (fx+ acc 1)
                  (fx+ e-prev p-cur)
                  (fx+ c-prev eff-m)
                  (fxquotient (fx* p-cur eff-p) 10000))
              (if (fx> e-prev c-prev) (fx+ 1 acc) 1))))))))

(def (shannon-mtp-adaptive-verify-width-piecewise
       (p-bp : :fixnum)
       (c2-bp : :fixnum)
       (c3-bp : :fixnum)
       (hw-cap : :fixnum)
       (max-rollout : :fixnum)
       (c3-observed? : :boolean)) => :fixnum
  (let* ((eff-hw (fxmax 1 hw-cap))
         (max-w  (fxmin (fxmax 0 max-rollout) (fx- eff-hw 1)))
         (eff-p  (fxmax 0 (fxmin 10000 p-bp)))
         (eff-c2 (fxmax 10001 c2-bp))
         (eff-c3 (fxmax 10001 c3-bp))
         (e2     (fx+ 10000 eff-p))
         (p2     (fxquotient (fx* eff-p eff-p) 10000))
         (e3     (fx+ e2 p2))
         (p3     (fxquotient (fx* p2 eff-p) 10000))
         (e4     (fx+ e3 p3)))
    (cond
      ((fx<= max-w 0) 1)
      ((fx= max-w 1) (if (fx> e2 eff-c2) 2 1))
      ((not c3-observed?)
       (if (or (fx>= eff-p 7500) (fx>= eff-c2 14500))
         3
         (if (fx> e2 eff-c2) 2 1)))
      (else
       (let* ((b2? (fx> e2 eff-c2))
              (be  (if b2? e2 10000))
              (bc  (if b2? eff-c2 10000))
              (bw  (if b2? 2 1)))
         (if (> (* e3 bc) (* be eff-c3))
           (if (fx>= max-w 3)
             (let* ((m3     (fxmax 300 (fx- eff-c3 eff-c2)))
                    (eff-c4 (fx+ eff-c3 m3)))
               (if (> (* e4 eff-c3) (* e3 eff-c4)) 4 3))
             3)
           bw))))))

(def (shannon-mtp-initial-seed-width
       (hw-cap : :fixnum)
       (max-rollout : :fixnum)
       (_split-ind-batch-ready? : :boolean := #f)) => :fixnum
  (let ((eff-hw (fxmax 1 hw-cap))
        (max-b  (fx+ 1 (fxmax 0 max-rollout))))
    (fxmin eff-hw (fxmin 2 max-b))))

(def (mtp-effective-draft-source (neural-n : :fixnum) (total-vn : :fixnum)) => :symbol
  (cond
    ((fx>= neural-n 1) 'mtp)
    ((fx>= total-vn 2) 'other)
    (else 'none)))

(def (shannon-mtp-adaptive-verify-width-direct-us
       (p-bp : :fixnum)
       (e2-m : :fixnum)
       (e3-m : :fixnum)
       (e4-m : :fixnum)
       (t2-us : :fixnum)
       (t3-us : :fixnum)
       (t4-us : :fixnum)
       (hw-cap : :fixnum)
       (max-rollout : :fixnum)) => :fixnum
  (let* ((eff-hw (fxmax 1 hw-cap))
         (max-w  (fxmin (fxmax 0 max-rollout) (fx- eff-hw 1)))
         (eff-p  (fxmax 0 (fxmin 10000 p-bp)))
         (has3?  (and (fx> t3-us 0) (fx> e3-m 0)))
         (has4?  (and (fx>= max-w 3) (fx> t4-us 0) (fx> e4-m 0))))
    (cond
      ((fx<= max-w 0) 1)
      ((or (fx= max-w 1) (fx<= t2-us 0) (fx<= e2-m 0)) 2)
      ((and (not has3?) (not has4?))
       (if (fx>= eff-p 7500) 3 2))
      ((and (fx>= max-w 3) (not has4?) (fx>= eff-p 8500))
       4)
      (else
       (let* ((use3? (and has3? (> (* e3-m t2-us) (* e2-m t3-us))))
              (bw    (if use3? 3 2))
              (be    (if use3? e3-m e2-m))
              (bt    (if use3? t3-us t2-us)))
         (if (and has4? (> (* e4-m bt) (* be t4-us)))
           4
           bw))))))

(def (overram-linear-mtp-aux-graft-admissible?
       (over-ram? : :boolean) (has-rec? : :boolean) (has-moe? : :boolean)) => :boolean
  (not (and over-ram? has-rec? has-moe?)))

(def (overram-linear-spine-tip-extend-count
       (aux-branches : :fixnum) (aux-len : :fixnum)
       (base-n : :fixnum) (verify-cap : :fixnum) (prefix-matches? : :boolean)) => :fixnum
  (if (and (fx= aux-branches 0) prefix-matches?
           (fx>= base-n 2) (fx> aux-len base-n) (fx< base-n verify-cap))
    (fxmin (fx- verify-cap base-n) (fxmin 4 (fx- aux-len base-n)))
    0))

(def (overram-split-ind-effective-rollout-cap
       (has-moe? : :boolean) (has-rec? : :boolean)
       (over-ram? : :boolean) (split-ind-ready? : :boolean)
       (cfg-roll : :fixnum)) => :fixnum
  (if (and has-moe? has-rec? over-ram? split-ind-ready?)
    cfg-roll
    cfg-roll))

(def (overram-split-ind-mtp-turn-admissible?
       (over-ram? : :boolean) (split-ind-ready? : :boolean)
       (mtp-warm? : :boolean) (mtp-kv-synced? : :boolean)
       (hot0 : :fixnum) (cap : :fixnum) (n-exp : :fixnum)) => :boolean
  (if (not over-ram?)
    #t
    (let ((h (fxmax 0 hot0)))
      (and split-ind-ready? mtp-warm? mtp-kv-synced? (fx> n-exp 0)
           (or (fx>= (fx* h 100) (fx* n-exp 30))
               (and (fx>= (fx* cap 100) (fx* n-exp 28))
                    (fx>= (fx* h 100) (fx* n-exp 15))))))))

(def (overram-split-ind-mtp-active-rollout-floor
       (has-moe? : :boolean) (has-rec? : :boolean)
       (over-ram? : :boolean) (split-ind-ready? : :boolean)
       (cfg-roll : :fixnum) (ent-roll : :fixnum)) => :fixnum
  (if (and has-moe? has-rec? over-ram? split-ind-ready?)
    (fxmax ent-roll (fxmin cfg-roll 2))
    ent-roll))

(def (overram-mtp-roi-policy-kind
       (has-moe? : :boolean)
       (has-rec? : :boolean)
       (over-ram? : :boolean)
       (split-ind-batch-ready? : :boolean)) => :fixnum
  (cond
    ((not (and has-moe? has-rec? over-ram?)) 0)
    (split-ind-batch-ready? 1)
    (else 2)))

(def (overram-mtp-roi-policy-for
       (has-moe? : :boolean)
       (has-rec? : :boolean)
       (over-ram? : :boolean)
       (split-ind-batch-ready? : :boolean))
  (case (overram-mtp-roi-policy-kind has-moe? has-rec? over-ram? split-ind-batch-ready?)
    ((1) OverramMtpSpeculativeRoiPolicy.)
    ((2) OverramFastExitSpeculativeRoiPolicy.)
    (else MtpSpeculativeRoiPolicy.)))
