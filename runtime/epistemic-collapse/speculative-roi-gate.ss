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

(import (only-in :clan/poo/object .def .@ .has? .o))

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
  overram-mtp-roi-policy-for
  (struct-out speculative-roi-gate)
  make-speculative-roi-gate-from-policy
  speculative-roi-gate-reset!
  speculative-roi-gate-begin-turn!
  speculative-roi-gate-begin-turn-with-peer!
  speculative-roi-gate-arm-canary!
  speculative-roi-gate-admit?
  speculative-roi-gate-observe!
  speculative-roi-gate-sync-overram-infeasible!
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
  max-backoff: 64
  probe-waves: 2)

(.def MtpSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10200
  min-backoff: 16
  max-backoff: 64
  probe-waves: 2)

;; Over-RAM models with Split-Ind batch 1-CB (`CoupledRateDistortionPhaseTransitionLaw.lean`):
;; 3-wave aggregate Renewal-Reward canary probe + `obs >= 2` cold-spike immunity prevents
;; a single cold sidecar fault from locking a profitable MTP drafter into 128-wave backoff,
;; with bounded `[12, 48]` recovery window as Tier-1/Tier-2 residency warms up.
(.def OverramMtpSpeculativeRoiPolicy.
  min-obs:     4
  margin-bp:   10200
  min-backoff: 16
  max-backoff: 128
  probe-waves: 3)

;; Fast-exit Over-RAM policy (`CoalescedQ4kSxHotMoeDflashWidthAndOverramSlabSafety.lean` Thm 17):
;; bounds steady-state dead-probe overhead strictly below 3% even at `tau = 7.5x` when
;; Over-RAM multi-token `batch-1cb` is unavailable.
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

;; In-RAM DFlash exhibits bimodal token acceptance (`n_acc in 1..8`); Ratio-of-EWMAs
;; eliminates Jensen's Inequality overestimation (`E[T/N] > E[T]/E[N]`), and a 4-wave
;; aggregate probe rejects 1-wave flukes while surviving 1-wave unlucky misses.
(.def DflashSpeculativeRoiPolicy.
  min-obs:     6
  margin-bp:   10300
  min-backoff: 8
  max-backoff: 32
  probe-waves: 4)

;; In-RAM Strided DFlash carries fixed per-wave orchestration overhead calibrated
;; against steady-state B=1 (~1.12x wall tolerance) with 8-wave bimodal smoothing
;; (`UnifiedDecodeParityAndGovernanceSafety.lean`), 4-wave Renewal-Reward aggregate
;; canary probing (refuting 1-wave bimodal miss lockouts!), and fast 4..8 wave recovery.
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

;; Unbiased Renewal-Reward cost per accepted token (`E[T] / E[N]`):
;; refutes Jensen-biased `E[T/N] > E[T]/E[N]` on variable-length speculative waves.
(def (speculative-roi-gate-renewal-reward-cost
       (sum-time : :flonum)
       (sum-toks : :flonum)) => :flonum
  (fl/ (flmax 1e-3 sum-time) (flmax 1.0 sum-toks)))

;; Pure Lean-bound Catastrophic-Loss Fast-Exit (`shannon_catastrophic_roi_fast_exit_strided_tap_and_oopp_compile_prime_sound`):
;; Mild losses (`<= 1.75x` break-even) preserve the full `min-obs` smoothing window,
;; while catastrophic Over-RAM misses (`> 1.75x` break-even, e.g. `2.68x` on 35B MTP)
;; exit at `obs-cnt >= 2` with `2x` initial backoff instead of bleeding `min-obs` full waves.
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

;; Pure Lean-bound Dynamic-Width Zero-Hardcode Shannon Oracle-Impossibility 1-Wave Fast-Exit:
;; Checked on unclamped `raw-t` BEFORE the 3.0x outlier clamp. For any speculative wave of
;; dynamic proposed width `B = max(2, proposed-width)`, even a zero-entropy Shannon oracle
;; (`H(P_target | K) = 0, D_KL(P_target || Q_draft) = 0`) can accept at most
;; `N_max = max(B, max(1, w-toks))` tokens. When `raw-t > N_max * thr-cost`, breaking even
;; is information-theoretically impossible at width `B`; exits on wave 1 while preserving
;; full smoothing below `N_max * thr-cost` and adapting dynamically across `B = 2` MTP,
;; `B = 2..4` Suffix, and `B = 2..16` DFlash with ZERO hardcoded width constants!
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

;; Pure Lean-bound fast-exit backoff scaling:
;;   - Shannon `oracle-impossible?` (`raw-t > 4.0 * thr * max(1, w-toks)`): even a 100%-accurate
;;     zero-entropy oracle cannot break even without a residency change, so escalate directly to
;;     `min(max-backoff, max(min-backoff, 8 * min-backoff))` (`128` vs `32`), eliminating wasted
;;     mid-turn Over-RAM canary waves (`-538 ms` per turn on `Qwen4-35B-A3B`).
;;   - Mild 2-wave `catastrophic-loss`: preserves `min(max-backoff, max(min-backoff, 2 * min-backoff))`.
(def (speculative-roi-fast-exit-backoff
       (oracle-impossible? : :boolean)
       (min-backoff : :fixnum)
       (max-backoff : :fixnum)) => :fixnum
  (let* ((lo   (fxmax 1 min-backoff))
         (hi   (fxmax lo max-backoff))
         (mult (if oracle-impossible? 8 2)))
    (fxmin hi (fxmax lo (fx* lo mult)))))

;; Pure Lean-bound Over-RAM residency break-even gate (`overRamResidencyImproved` in
;; `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`):
;; incremental Over-RAM free-fills (`16 -> 90 -> 121` out of `256`) stay `< 75%` resident
;; and MUST NOT trigger false turn-boundary resets of proven Over-RAM infeasibility cooldowns.
(def (speculative-roi-overram-residency-improved?
       (live-hot : :fixnum)
       (n-experts : :fixnum)
       (exact-min-pct : :fixnum := 75)) => :boolean
  (and (fx> n-experts 0)
       (fx>= (fx* (fxmax 0 live-hot) 100)
             (fx* n-experts (fxmax 1 exact-min-pct)))))

;; Pure Lean-bound Over-RAM Split-Ind Mode-B warm residency threshold
;; (`OverramResidencyWakeAndRecurrentOpenSpanLaw.lean`):
;; `hot0 >= 50% * cap` AND (`hot0 >= 30% * E` OR (`cap >= 28% * E` ∧ `hot0 >= 20% * E`)).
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

;; Pure Lean-bound single-shot mid-turn residency crossing canary wake (`SMH-2a`,
;; `overramMidturnResidencyCanaryWake`): wakes an Over-RAM Split-Ind MTP gate out
;; of cold-boot cooldown AT MOST ONCE per turn (`wake-used? = #f`) the instant
;; free Tier-1 fills lift `hot0` across warm residency (or grow by >= 10% of `E`).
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

;; Pure Lean-bound turn-boundary Over-RAM ROI persistence & Turn-1 cold-boot guard
;; (`turnBoundaryRoiSkipRem` in `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`, `OR-ROI-3a/3e`):
;; enforces `>= min-backoff` whenever `over-ram?` and `(not residency-improved?)` (including
;; Turn-1 cold-boot `skip-rem = 0` so cold Over-RAM never pays a sacrificial 10s verify probe!),
;; while resetting immediately to `0` on In-RAM (`over-ram? = #f`) or improved residency (`>= 75%`).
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

;; Pure Lean-bound cross-drafter turn-boundary lock (`overRamCrossDrafterTurnSkip` in
;; `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`):
;; if EITHER drafter (`MTP` or `Suffix/Trace-JIT`) proved the shared Over-RAM target
;; verifier infeasible, BOTH drafters inherit `max(mtp-skip, sx-skip)` across turns.
(def (speculative-roi-cross-drafter-turn-skip
       (over-ram? : :boolean)
       (residency-improved? : :boolean)
       (mtp-skip : :fixnum)
       (sx-skip : :fixnum)
       (min-backoff : :fixnum)
       (max-backoff : :fixnum)) => :fixnum
  (speculative-roi-turn-boundary-skip-rem
    over-ram? residency-improved? (fxmax mtp-skip sx-skip) min-backoff max-backoff))

;; Pure Lean-bound right-censored geometric survival sufficient statistics
;; (`ShannonMtpHorizonAndStagingRingLaw.lean` `SMH-1a`):
;; `E[passed] / E[tested] = p` identically for EVERY dynamic draft width `dr >= 1`!
(def (mtp-censored-passed (dr : :fixnum) (n-acc : :fixnum)) => :fixnum
  (fxmin (fxmax 0 dr) (fxmax 0 (fx- n-acc 1))))

(def (mtp-censored-tested (dr : :fixnum) (n-acc : :fixnum)) => :fixnum
  (fxmin (fxmax 0 dr) (fxmax 1 n-acc)))

;; Pure Lean-bound dimensionless Shannon Renewal-Reward adaptive MTP verification width (`SMH-1a`):
;; admits draft step `w` (`B = 1 + w`) strictly while `p_w * C_{w-1} > delta-bp * E_{w-1}`
;; (`E_w / C_w > E_{w-1} / C_{w-1}`), breaking mainstream fixed `W = 1` / blind `W = 3` shackles.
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

;; Pure Lean-bound Affine-Cost Shannon Renewal-Reward adaptive MTP verification width
;; (`ShannonMtpHorizonAndStagingRingLaw.lean` §6):
;; models speculative wave cost `C(w) = 10000 + entry-bp + w * marg-bp` for `w >= 1`,
;; climbing past `B = 2`'s fixed-entry dip to amortize `entry-bp` across `B = 3..4`
;; and admitting `1 + w*` strictly when peak expected tokens beat peak cost (`e-best > c-best`).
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

;; Pure Lean-bound Empirical Piecewise Renewal-Reward MTP Horizon (`SMH-8b`,
;; `shannonMtpPiecewiseOptimalWidth` in `ShannonMtpHorizonAndStagingRingLaw.lean`):
;; unifies BOTH convex `M = 2 -> M = 4` step-cliff silicon (`B = 2` zero-barrier fast path)
;; AND concave `B = 1 -> M = 4` entry-cliff silicon via exact cross-multiplication on
;; separately-measured `c2-bp` (`B = 2`) and `c3-bp` (`B = 3`) cost ratios.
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

;; Pure Lean-bound Initial Seed Width before EWMA calibration (`SMH-8b`):
;; anchors Wave 1 at `B = 2` (`min(hw-cap, min(2, 1 + max-rollout))`) so the zero-barrier
;; `M = 2` fast path is measured directly without risking false ROI lockout on moderate-entropy
;; prompts, while `shannon-mtp-adaptive-verify-width-piecewise` automatically probes `B = 3`
;; on Wave 2 whenever `c2 >= 14500` (concave `M = 4` entry cliff) or `p >= 7500`.
(def (shannon-mtp-initial-seed-width
       (hw-cap : :fixnum)
       (max-rollout : :fixnum)
       (_split-ind-batch-ready? : :boolean := #f)) => :fixnum
  (let ((eff-hw (fxmax 1 hw-cap))
        (max-b  (fx+ 1 (fxmax 0 max-rollout))))
    (fxmin eff-hw (fxmin 2 max-b))))

;; Pure Lean-bound strict neural-origin MTP draft attribution (`ShannonMtpHorizonAndStagingRingLaw.lean` §5b):
;; attributes a wave to `'mtp` IFF the neural `SubMsDraftSlotIface` produced `>= 1` draft tokens;
;; prevents desynced-cooldown non-neural waves (`neural-n == 0`) from poisoning `mtp-roi-gate`.
(def (mtp-effective-draft-source (neural-n : :fixnum) (total-vn : :fixnum)) => :symbol
  (cond
    ((fx>= neural-n 1) 'mtp)
    ((fx>= total-vn 2) 'other)
    (else 'none)))

;; Pure Lean-bound Assumption-Free Empirical Direct-Microsecond Renewal-Reward MTP Horizon
;; (`shannonMtpDirectUsOptimalWidth` in `ShannonMtpHorizonAndStagingRingLaw.lean`, `SMH-12`):
;; compares empirical per-width accepted yield `e2-m/e3-m/e4-m` (milli-tokens) directly
;; against empirical wave latencies `t2-us/t3-us/t4-us` (us) via global argmax across `{2, 3, 4}`,
;; never letting a non-convex `B = 3` dip mask a strictly superior aligned `M = 4` (`B = 4`) quantum!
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

;; Pure Lean-bound Over-RAM linear MTP purity (`ShannonMtpHorizonAndStagingRingLaw.lean` §5c):
;; prevents aux sibling tree-grafting on Over-RAM recurrent MoE (`gdn-ro = 2` tree compaction
;; + `M = 4` tile cliff).
(def (overram-linear-mtp-aux-graft-admissible?
       (over-ram? : :boolean) (has-rec? : :boolean) (has-moe? : :boolean)) => :boolean
  (not (and over-ram? has-rec? has-moe?)))

;; Pure Lean-bound zero-GPU pure-linear Spine-Tip extension count (`overramLinearSpineTipExtendCount`):
;; strictly requires `aux-branches == 0` (preserving `gdn-ro = 1` linear replay) and exact prefix match.
(def (overram-linear-spine-tip-extend-count
       (aux-branches : :fixnum) (aux-len : :fixnum)
       (base-n : :fixnum) (verify-cap : :fixnum) (prefix-matches? : :boolean)) => :fixnum
  (if (and (fx= aux-branches 0) prefix-matches?
           (fx>= base-n 2) (fx> aux-len base-n) (fx< base-n verify-cap))
    (fxmin (fx- verify-cap base-n) (fxmin 4 (fx- aux-len base-n)))
    0))

;; Pure Lean-bound Over-RAM `Split-Ind` effective rollout cap (`overramSplitIndEffectiveRolloutCap`):
;; preserves `cfg-roll` on Over-RAM 1-layer MTP sidecars (avoiding degraded step-3+ rollout).
(def (overram-split-ind-effective-rollout-cap
       (has-moe? : :boolean) (has-rec? : :boolean)
       (over-ram? : :boolean) (split-ind-ready? : :boolean)
       (cfg-roll : :fixnum)) => :fixnum
  (if (and has-moe? has-rec? over-ram? split-ind-ready?)
    cfg-roll
    cfg-roll))

;; Pure Lean-bound cap-monotonic Split-Ind Over-RAM MTP turn admission (`ShannonMtpHorizonAndStagingRingLaw.lean` §5c):
;; admits warmed `C_env`-bounded pools (`cap >= 28% * E ∧ hot0 >= 15% * E`) or global warm residency
;; (`hot0 >= 30% * E`) when hardware-indirect Split-Ind is ready while rejecting cold boot (`hot0 = 16 / 256`).
;; Strictly monotone in BOTH `hot0` and `cap` (generous RAM `cap = 128` never locks out MTP!).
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

;; Pure Lean-bound Over-RAM Split-Ind `M = 4` tile-quantum active rollout floor:
;; keeps `active` entropy waves at `min(cfg-roll, 2)` (`B = 3`) instead of dropping to `B = 2`.
(def (overram-split-ind-mtp-active-rollout-floor
       (has-moe? : :boolean) (has-rec? : :boolean)
       (over-ram? : :boolean) (split-ind-ready? : :boolean)
       (cfg-roll : :fixnum) (ent-roll : :fixnum)) => :fixnum
  (if (and has-moe? has-rec? over-ram? split-ind-ready?)
    (fxmax ent-roll (fxmin cfg-roll 2))
    ent-roll))

;; Pure Lean-bound Split-Ind Over-RAM adaptive ROI policy selector (`SMH-1b`):
;;   0 = In-RAM `MtpSpeculativeRoiPolicy.`
;;   1 = Split-Ind Over-RAM `OverramMtpSpeculativeRoiPolicy.` (`min-obs=4, min-backoff=16`)
;;   2 = Non-split Over-RAM `OverramFastExitSpeculativeRoiPolicy.` (`min-obs=2, min-backoff=64`)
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

;; mode: 0 = active, 1 = canary, 2 = probe/probation
(defstruct speculative-roi-gate
  ((min-obs     : :fixnum)
   (margin-mult : :flonum)
   (min-backoff : :fixnum)
   (max-backoff : :fixnum)
   (probe-waves : :fixnum)
   (eff-us      : :flonum)
   (time-ewma   : :flonum)
   (toks-ewma   : :flonum)
   (probe-cnt   : :fixnum)
   (probe-time  : :flonum)
   (probe-toks  : :flonum)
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
         (pw0 (if (.has? pol probe-waves) (:- (.@ pol probe-waves) :fixnum) 2))
         (ok? (speculative-roi-policy-valid? mo mbp lo hi))
         (e-mo (if ok? mo 4))
         (e-bp (if ok? mbp 10200))
         (e-lo (if ok? lo 16))
         (e-hi (if ok? hi 64))
         (e-pw (fxmax 1 (fxmin 8 pw0))))
    (make-speculative-roi-gate
      e-mo (fl/ (exact->inexact e-bp) 10000.0) e-lo e-hi e-pw
      0.0 0.0 1.0 0 0.0 0.0
      0 0 e-lo 0 0)))

(def (speculative-roi-gate-reset! (g : speculative-roi-gate)) => :void
  (using (s g :- speculative-roi-gate)
    (set! s.eff-us 0.0)
    (set! s.time-ewma 0.0)
    (set! s.toks-ewma 1.0)
    (set! s.probe-cnt 0)
    (set! s.probe-time 0.0)
    (set! s.probe-toks 0.0)
    (set! s.obs-cnt 0)
    (set! s.skip-rem 0)
    (set! s.backoff-cur s.min-backoff)
    (set! s.roi-skips 0)
    (set! s.mode 0))
  (void))

;; Turn-boundary ROI transition (`OR-ROI-3` / `OR-ROI-3d`):
;; eliminates per-turn Over-RAM catastrophic probe amnesia AND cross-drafter
;; `trace-jit-wave` sibling leaks while preserving immediate reset on In-RAM
;; models or whenever Tier-1 residency crosses the exact threshold (`>= 75%`).
(def (speculative-roi-gate-begin-turn-with-peer!
       (g : speculative-roi-gate)
       (over-ram? : :boolean)
       (residency-improved? : :boolean)
       (peer-skip-rem : :fixnum)) => :void
  (using (s g :- speculative-roi-gate)
    (let ((next-skip (speculative-roi-cross-drafter-turn-skip
                       over-ram? residency-improved? s.skip-rem peer-skip-rem s.min-backoff s.max-backoff)))
      (if (fx> next-skip 0)
        (begin
          (set! s.probe-cnt 0)
          (set! s.probe-time 0.0)
          (set! s.probe-toks 0.0)
          (set! s.backoff-cur (fxmax s.backoff-cur next-skip))
          (set! s.skip-rem next-skip)
          (set! s.mode 0))
        (speculative-roi-gate-reset! g))))
  (void))

(def (speculative-roi-gate-begin-turn!
       (g : speculative-roi-gate)
       (over-ram? : :boolean)
       (residency-improved? : :boolean := #f)) => :void
  (speculative-roi-gate-begin-turn-with-peer! g over-ram? residency-improved? 0))

;; Wake an in-cooldown gate into a guarded canary probe on a detected entropy-drop phase shift.
(def (speculative-roi-gate-arm-canary! (g : speculative-roi-gate)) => :void
  (using (s g :- speculative-roi-gate)
    (set! s.probe-cnt 0)
    (set! s.probe-time 0.0)
    (set! s.probe-toks 0.0)
    (set! s.skip-rem 0)
    (set! s.mode 1))
  (void))

(def (speculative-roi-gate-in-cooldown? (g : speculative-roi-gate)) => :boolean
  (fx> (speculative-roi-gate-skip-rem g) 0))

;; Cross-drafter shared Over-RAM target verifier cooldown synchronization:
;; once any Over-RAM drafter proves the shared target verifier exceeds the Shannon
;; oracle-impossibility bound, silence sibling Over-RAM drafters for `backoff-waves`
;; instead of paying redundant catastrophic probe waves on the exact same target verifier.
(def (speculative-roi-gate-sync-overram-infeasible!
       (g : speculative-roi-gate)
       (backoff-waves : :fixnum)) => :void
  (using (s g :- speculative-roi-gate)
    (let ((bk (fxmin s.max-backoff (fxmax s.min-backoff backoff-waves))))
      (when (fx< s.skip-rem bk)
        (set! s.backoff-cur (fxmax s.backoff-cur bk))
        (set! s.skip-rem bk)
        (set! s.probe-cnt 0)
        (set! s.probe-time 0.0)
        (set! s.probe-toks 0.0)
        (set! s.mode 0))))
  (void))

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

;; Full end-to-end Ratio-of-EWMAs observation in consistent latency units (`us` or `ms`):
;;   - `admitted? = #t`: `wave-t = draft + verify + extra`, `wave-toks = n-acc`
;;   - `admitted? = #f`: `wave-t = draft + base-b1`, `wave-toks = 1.0`
;; Tracks `E[T_wave] / E[N_acc]` instead of biased `E[T_wave / N_acc]` (refuting
;; Jensen's Inequality overestimation on bimodal DFlash acceptance).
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
       (calibrated? : :boolean := #t)
       (proposed-width : :fixnum := 4)
       (transient-miss-burst? : :boolean := #f)) => :void
  (using (s g :- speculative-roi-gate)
    (when (and (not cold-tape?) calibrated? (fl> base-b1-t 0.0) (fx> n-acc 0))
      (let* ((w-toks (if admitted? (exact->inexact n-acc) 1.0))
             (raw-t  (if admitted?
                       (flmax 1e-3 (fl+ (flmax 0.0 draft-t)
                                        (fl+ (flmax 0.0 verify-t) (flmax 0.0 extra-t))))
                       (fl+ (flmax 0.0 draft-t) base-b1-t)))
             ;; Outlier clamp at 3.0 * base-b1 per token prevents one-off post-prefill stalls
             ;; from poisoning EWMA while preserving full sensitivity to genuine >1.03x losses.
             (w-t    (flmin raw-t (fl* 3.0 (fl* base-b1-t w-toks))))
             (obs    (speculative-roi-gate-renewal-reward-cost w-t w-toks))
             (thr    (fl* s.margin-mult base-b1-t)))
        (cond
          ;; Canary probe wave 1 (`mode = 1`):
          ;; - For `probe-waves <= 2` (MTP/Suffix): negative wave immediately doubles backoff;
          ;;   positive wave enters 1-wave probation (`mode = 2`).
          ;; - For `probe-waves >= 3` (bimodal DFlash): accumulates full multi-wave aggregate
          ;;   probe window so a single unlucky `n_acc = 1` wave cannot lock out a 50 tok/s drafter.
          ((fx= s.mode 1)
           (if (fx<= s.probe-waves 2)
             (if (fl<= obs thr)
               (begin
                 (set! s.probe-cnt 1)
                 (set! s.probe-time w-t)
                 (set! s.probe-toks w-toks)
                 (set! s.time-ewma w-t)
                 (set! s.toks-ewma w-toks)
                 (set! s.eff-us obs)
                 (set! s.obs-cnt 1)
                 (set! s.skip-rem 0)
                 (set! s.mode (if (fx<= s.probe-waves 1) 0 2)))
               (let ((nxt (fxmin s.max-backoff (fxmax s.min-backoff (fx* s.backoff-cur 2)))))
                 (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                 (set! s.backoff-cur nxt)
                 (set! s.skip-rem nxt)
                 (set! s.mode 0)))
             (if (and admitted?
                      (speculative-roi-oracle-impossible-fast-exit?
                        1 s.min-obs raw-t w-toks thr proposed-width transient-miss-burst?))
               (let ((nxt (fxmin s.max-backoff (fxmax s.min-backoff (fx* s.backoff-cur 2)))))
                 (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                 (set! s.backoff-cur nxt)
                 (set! s.skip-rem nxt)
                 (set! s.mode 0))
               (begin
                 (set! s.probe-cnt 1)
                 (set! s.probe-time w-t)
                 (set! s.probe-toks w-toks)
                 (set! s.skip-rem 0)
                 (set! s.mode 2)))))
          ;; Probe / probation (`mode = 2`):
          ((fx= s.mode 2)
           (if (fx<= s.probe-waves 2)
             (if (fl<= obs thr)
               (let* ((te1 (if (fx= s.obs-cnt 0) w-t    (fl+ (fl* 0.75 s.time-ewma) (fl* 0.25 w-t))))
                      (ke1 (if (fx= s.obs-cnt 0) w-toks (fl+ (fl* 0.75 s.toks-ewma) (fl* 0.25 w-toks)))))
                 (set! s.time-ewma te1)
                 (set! s.toks-ewma ke1)
                 (set! s.eff-us    (speculative-roi-gate-renewal-reward-cost te1 ke1))
                 (set! s.obs-cnt   (fx+ s.obs-cnt 1))
                 (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                 (set! s.backoff-cur s.min-backoff)
                 (set! s.skip-rem 0)
                 (set! s.mode 0))
               (begin
                 (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                 (set! s.skip-rem s.backoff-cur)
                 (set! s.mode 0)))
             ;; Multi-wave aggregate probe (`probe-waves >= 3`):
             ;; evaluates true aggregate throughput `probe-time / probe-toks <= thr` at window end.
             (let ((pc1 (fx+ s.probe-cnt 1))
                   (pt1 (fl+ s.probe-time w-t))
                   (pk1 (fl+ s.probe-toks w-toks)))
               (set! s.probe-cnt pc1)
               (set! s.probe-time pt1)
               (set! s.probe-toks pk1)
               (when (fx>= pc1 s.probe-waves)
                 (let ((agg-eff (speculative-roi-gate-renewal-reward-cost pt1 pk1)))
                   (set! s.probe-cnt 0) (set! s.probe-time 0.0) (set! s.probe-toks 0.0)
                   (if (fl<= pt1 (fl* thr pk1))
                     (let ((inv-n (fl/ 1.0 (exact->inexact pc1))))
                       (set! s.time-ewma (fl* pt1 inv-n))
                       (set! s.toks-ewma (fl* pk1 inv-n))
                       (set! s.eff-us    agg-eff)
                       (set! s.obs-cnt   2)
                       (set! s.backoff-cur s.min-backoff)
                       (set! s.skip-rem  0)
                       (set! s.mode      0))
                     (let ((nxt (fxmin s.max-backoff (fxmax s.min-backoff (fx* s.backoff-cur 2)))))
                       (set! s.backoff-cur nxt)
                       (set! s.skip-rem nxt)
                       (set! s.mode 0))))))))
          ;; Active mode (`mode = 0`): unbiased Renewal-Reward `E[T]/E[N]` (`time-ewma <= thr * toks-ewma`).
          (else
           (let* ((cnt1  (fx+ s.obs-cnt 1))
                  (base-a (if (fx>= s.min-obs 8) 0.125 0.25))
                  ;; Exact unbiased Renewal-Reward sample mean across `[1 .. min-obs]`
                  ;; (`alpha = 1/cnt1`), refuting Wave-1 `0.75^3 = 42.2%` initialization bias.
                  (alpha (flmax base-a (fl/ 1.0 (exact->inexact cnt1))))
                  (keep  (fl- 1.0 alpha))
                  (te1  (if (fx= s.obs-cnt 0) w-t    (fl+ (fl* keep s.time-ewma) (fl* alpha w-t))))
                  (ke1  (if (fx= s.obs-cnt 0) w-toks (fl+ (fl* keep s.toks-ewma) (fl* alpha w-toks))))
                  (eff1 (speculative-roi-gate-renewal-reward-cost te1 ke1)))
             (set! s.time-ewma te1)
             (set! s.toks-ewma ke1)
             (set! s.eff-us    eff1)
             (set! s.obs-cnt   cnt1)
             (cond
               ((and (fx>= cnt1 s.min-obs) (fl> te1 (fl* thr ke1)))
                (set! s.backoff-cur s.min-backoff)
                (set! s.skip-rem s.min-backoff)
                (set! s.mode 0))
               (else
                (let ((ora? (and admitted?
                                 (speculative-roi-oracle-impossible-fast-exit?
                                   cnt1 s.min-obs raw-t w-toks thr proposed-width transient-miss-burst?))))
                  (when (or ora?
                            (speculative-roi-catastrophic-loss-fast-exit? cnt1 s.min-obs te1 ke1 thr s.probe-waves))
                    (let ((fast-bk (speculative-roi-fast-exit-backoff ora? s.min-backoff s.max-backoff)))
                      (set! s.backoff-cur fast-bk)
                      (set! s.skip-rem fast-bk)
                      (set! s.mode 0))))))))))))
  (void))
