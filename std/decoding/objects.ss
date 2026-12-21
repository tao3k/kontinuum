;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Standard Decoding Algorithms & Shannon/BPAT Governance Core (`Std.Decoding`,
;;; `InramHeadroomQ4ArenaAndStdDecodingPurityLaw.lean` Theorems 9-15).
;;;
;;; Strictly ZERO upward imports (`Std` plane only), ZERO C/FFI, 1-to-1 with Lean 4.

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/protocols/decoding-contract
        "types.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  +std-decoding-quantum-4to8-max-bps+
  +std-decoding-cal-q16-min+
  +std-decoding-cal-b2-init+
  +std-decoding-cal-b2-max+
  +std-decoding-cal-obs-floor+
  +std-decoding-prefetch-static-h-cap-mbits+
  decoding-ratio-bps
  decoding-quantum-step-4-to-8-admitted?
  std-decoding-unbiased-b2-cal-q16
  std-decoding-hw-tau-bucket
  std-decoding-quantum-ceiling
  std-decoding-adaptive-quantum-ratio-bps
  std-decoding-quantum-fill-width
  std-decoding-predraft-h-cap-mbits
  std-decoding-prefetch-h-cap-mbits
  std-decoding-prefetch-launch-admissible?
  std-decoding-roi-observe-admissible?
  std-decoding-adaptive-union-cap-pct
  std-decoding-mi-preserving-union-cap-pct
  std-decoding-horizon-saturated?
  std-decoding-next-horizon-sat-streak
  std-decoding-cert-relax-dwell-threshold
  std-decoding-cert-relax-h-admissible?
  std-decoding-b1-t1-calibration-mode
  std-decoding-inram-coal-init-tau-milli
  std-decoding-precommit-entropy-sync-dispatch
  std-decoding-postwave-entropy-poll-required?
  std-decoding-silicon-entropy-ewma-next-mbits
  std-decoding-robust-t1-obs-us
  std-decoding-next-t1-us-ewma
  std-decoding-bf16-ground-width-bucket
  std-decoding-bf16-ground-rows-per-tg
  std-decoding-bf16-v4-admissible?
  std-decoding-symmetric-roi-base-b1-us
  std-decoding-async-stash-cap-flush-admissible?
  std-decoding-inram-eblk-backoff-next
  eagle-adaptive-tree-width
  bpat-renewal-reward-admits?
  jacobi-adaptive-window-width
  BpatGovernorDecodingProto.
  DflashDecodingProto.
  Eagle3DecodingProto.
  Eagle4DecodingProto.
  JacobiDecodingProto.
  canonical-std-decoding-specs)

(def +std-decoding-quantum-4to8-max-bps+        11800)
(def +std-decoding-cal-q16-min+                 65536) ;; 1.00x
(def +std-decoding-cal-b2-init+                 75366) ;; 1.15x (unbiased Bernoulli r=1 prior)
(def +std-decoding-cal-b2-max+                  95027) ;; 1.45x (eliminates 2.25x B=2 saturation trap)
(def +std-decoding-cal-obs-floor+               55705) ;; 0.85x
(def +std-decoding-prefetch-static-h-cap-mbits+  1950)

;; Pure Lean-bound Unbiased Bernoulli `r = 1` (`B = 2`) Calibration Update
;; (`stdDecodingUnbiasedB2CalQ16` in `UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw.lean`):
;; Slot `r = 1` is an uncensored Bernoulli indicator `acc1 in {0, 1}`, NEVER right-censored.
;; Bounded strictly in `[1.00x, 1.45x]`, zero upward drift when calibrated, monotone retreat on misses.
(def (std-decoding-unbiased-b2-cal-q16
       (prev-q16 : :fixnum)
       (real-acc : :fixnum)
       (p1-milli : :fixnum)
       (prop-width : :fixnum)) => :fixnum
  (let ((pq (fxmax +std-decoding-cal-q16-min+ (fxmin +std-decoding-cal-b2-max+ prev-q16))))
    (if (fx< prop-width 2)
      pq
      (let* ((acc1-m (if (fx>= real-acc 2) 1000 0))
             (p1-c   (fxmax 0 (fxmin 1000 p1-milli)))
             (num    (* (+ acc1-m 250) 65536))
             (den    (fx+ p1-c 250))
             (obs    (quotient (+ num (fxquotient den 2)) den))
             (oc     (fxmax +std-decoding-cal-obs-floor+ (fxmin +std-decoding-cal-b2-max+ obs)))
             (nxt    (fxquotient (fx+ (fx* 3 pq) oc) 4)))
        (fxmax +std-decoding-cal-q16-min+ (fxmin +std-decoding-cal-b2-max+ nxt))))))

;; Pure Lean-bound Hardware Tile Tau Bucket (`hwTauBucket` in Lean 4).
(def (std-decoding-hw-tau-bucket (b : :fixnum)) => :fixnum
  (cond
    ((fx<= b 1) 0)
    ((fx= b 2)  2)
    ((fx<= b 4) 4)
    ((fx<= b 8) 8)
    (else       16)))

;; Pure Lean-bound Hardware Tile Quantum Ceiling (`stdDecodingQuantumCeiling` in Lean 4).
(def (std-decoding-quantum-ceiling (k : :fixnum) (added : :fixnum)) => :fixnum
  (cond
    ((and (fx>= k 3) (fx<= k 8))  (fxmin added 8))
    ((and (fx>= k 9) (fx<= k 16)) (fxmin added 16))
    (else k)))

;; Pure Lean-bound Complete Bucket-4 -> Bucket-8 Adaptive Quantum Ratio Ceiling in bps
;; (`stdDecodingAdaptiveQuantumRatioBps` in Lean 4):
;; admits BOTH `3 -> 8` and `4 -> 8` (identical hardware bucket 4) up to `11800` bps (`1.18x`)
;; strictly under Renewal-Reward dominance, while rejecting Over-RAM spikes (`> 1.18x`).
(def (std-decoding-adaptive-quantum-ratio-bps (best-k : :fixnum) (ceil-k : :fixnum)) => :fixnum
  (let ((bb (if (fx<= best-k 2) 2 (if (fx<= best-k 4) 4 (if (fx<= best-k 8) 8 16))))
        (cb (if (fx<= ceil-k 2) 2 (if (fx<= ceil-k 4) 4 (if (fx<= ceil-k 8) 8 16)))))
    (cond
      ((fx= bb cb) 10800)
      ((and (fx= bb 4) (fx= cb 8)) +std-decoding-quantum-4to8-max-bps+)
      (else 10800))))

;; Pure Lean-bound Exact Integer Renewal-Reward Quantum Dark-Slot Fill Selector
;; (`stdDecodingQuantumFillWidth` in Lean 4).
(def (std-decoding-quantum-fill-width
       (best-k : :fixnum)
       (added : :fixnum)
       (tau-best-milli : :fixnum)
       (tau-ceil-milli : :fixnum)
       (el-best-milli : :fixnum)
       (el-ceil-milli : :fixnum)
       (c-obs-milli : :fixnum)
       (quantum-ratio-bps : :fixnum := -1)) => :fixnum
  (let* ((q-ceil (std-decoding-quantum-ceiling best-k added))
         (r-bps  (if (fx> quantum-ratio-bps 0)
                   quantum-ratio-bps
                   (std-decoding-adaptive-quantum-ratio-bps best-k q-ceil))))
    (if (and (fx> q-ceil best-k)
             (<= (* tau-ceil-milli 10000) (* tau-best-milli r-bps))
             (> (* el-ceil-milli (+ tau-best-milli c-obs-milli))
                (* el-best-milli (+ tau-ceil-milli c-obs-milli))))
      q-ceil
      best-k)))

;; Pure Lean-bound Antitone Pre-Draft & Prefetch Entropy Ceilings (`shannonPredraftHCapMbits`,
;; `stdDecodingPrefetchHCapMbits`, `stdDecodingPrefetchLaunchAdmissible` in Lean 4):
;; Guarantees zero aux-preempted prefetch discards and zero commit-vs-predraft mismatch.
(def (std-decoding-predraft-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (cond
    ((fx<= tau2-milli 1350) 2100)
    ((fx>= tau2-milli 1500) 1750)
    (else (fx- 2100 (fxquotient (fx* (fx- tau2-milli 1350) 350) 150)))))

(def (std-decoding-prefetch-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (fxmin +std-decoding-prefetch-static-h-cap-mbits+
         (std-decoding-predraft-h-cap-mbits tau2-milli)))

(def (std-decoding-prefetch-launch-admissible?
       (preempted-by-aux? : :boolean)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (tau2-milli : :fixnum)) => :boolean
  (and (not preempted-by-aux?)
       (or (not live-h-valid?)
           (fx<= live-h-mbits (std-decoding-prefetch-h-cap-mbits tau2-milli)))))

;; Pure Lean-bound Single-Authority In-RAM `eblk` ROI Isolation
;; (`stdDecodingRoiObserveAdmissible` in `SingleAuthorityEblkUnionCapAndHorizonSaturationLaw.lean`):
;; - Verified speculative waves (`verified? = #t`) ALWAYS report full draft+verify+flush
;;   latency to outer `SpeculativeRoiGate` when not force-unthrottled.
;; - Over-RAM unverified `eblk` waves (`inram-strided? = #f`) remain observed for strict
;;   cold-DMA protection.
;; - In-RAM unverified `eblk` waves (`inram-strided? = #t, verified? = #f`) are governed
;;   solely by the bounded inner `eblk` pause state machine, eliminating double-authority
;;   cooldown lockouts and 4-wave canary-probe poisoning.
(def (std-decoding-roi-observe-admissible?
       (inram-strided? : :boolean)
       (verified? : :boolean)
       (force-unthrottled? : :boolean)) => :boolean
  (and (not force-unthrottled?)
       (or verified? (not inram-strided?))))

;; Pure Lean-bound Shannon Entropy-Adaptive Wave-Union Cap (`adaptiveUnionCapPct` in Lean 4):
;; `ZeroUlpExact` (`cert-rank >= 2`) and `base-pct <= 0` strictly return `0` (unbounded exact).
(def (std-decoding-adaptive-union-cap-pct
       (cert-rank : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (if (or (fx>= cert-rank 2) (fx<= base-pct 0))
    0
    (let ((eff-base (fxmax 125 (fxmin 300 base-pct))))
      (cond
        ((or (fx= cert-rank 1) (not live-h-valid?)) eff-base)
        ((fx<= live-h-mbits 1500) (fxmin eff-base 125))
        ((fx<= live-h-mbits 2500) (fxmin eff-base 150))
        (else eff-base)))))

;; Pure Lean-bound Entropy-Stratified Asymmetric Root-Exact Mutual-Information-Preserving
;; Wave-Union Cap (`stdDecodingMiPreservingUnionCapPct` in Lean 4):
;; Applies the exact entropy-stratified `b-floor` (`200% / 225% / 250%`) uniformly across
;; both `BoundedKl (0)` and `ArgmaxInvariant (1)` (Row 0 is 100% 0-ULP exact on both!),
;; eliminating the `200% -> 250%` (+4 experts/layer) margin-snap cliff while preserving
;; `ZeroUlpExact (2) -> 0` (unbounded exact), zero `125%` starvation, and full monotonicity
;; in `B`, `H`, and `cert-rank`.
(def (std-decoding-mi-preserving-union-cap-pct
       (B : :fixnum)
       (cert-rank : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (if (or (fx>= cert-rank 2) (fx<= base-pct 0) (fx<= B 1) (fx> B 16))
    0
    (let* ((adapt   (std-decoding-adaptive-union-cap-pct cert-rank live-h-valid? live-h-mbits base-pct))
           (b-floor (cond
                      ((fx= B 2) 125)
                      ((fx<= B 4) 175)
                      ((and live-h-valid? (fx<= live-h-mbits 1500)) 200)
                      ((and live-h-valid? (fx<= live-h-mbits 2500)) 225)
                      (else 250))))
      (fxmin 300 (fxmax adapt b-floor)))))

;; Pure Lean-bound Full-Horizon Saturation Guard (`stdDecodingHorizonSaturated` /
;; `stdDecodingNextHorizonSatStreak` in Lean 4):
;; Requires full active-block saturation (`need-k >= max(8, cur-blk)`) before advancing
;; `horizon-sat-streak` toward `bd = 16`, eliminating partial `7/8` ping-pong thrash while
;; keeping full `8/8` high-acceptance waves unlocked for `bd = 16`.
(def (std-decoding-horizon-saturated? (need-k : :fixnum) (cur-blk : :fixnum)) => :boolean
  (fx>= need-k (fxmax 8 cur-blk)))

(def (std-decoding-next-horizon-sat-streak
       (need-k : :fixnum) (cur-blk : :fixnum) (prev-streak : :fixnum)) => :fixnum
  (if (std-decoding-horizon-saturated? need-k cur-blk)
    (fx+ (fxmax 0 prev-streak) 1)
    0))

;; Pure Lean-bound Asymmetric Root-Exact Certificate Relaxation Dwell Threshold
;; (`certRelaxDwellThreshold` in `MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean`):
;; Under `asym-root-exact? = #t` (Row 0 + `B=1` remain 0-ULP exact under `ArgmaxInvariant`),
;; relaxing `ZeroUlpExact (2) -> ArgmaxInvariant (1)` requires `1` calm confirmation wave,
;; while `1 -> 0` and all non-asymmetric regimes strictly preserve `2`-wave dwell.
(def (std-decoding-cert-relax-dwell-threshold
       (asym-root-exact? : :boolean) (cur-rank : :fixnum)) => :fixnum
  (if (and asym-root-exact? (fx= cur-rank 2)) 1 2))

;; Pure Lean-bound Entropy-Monotone Certificate Relaxation Hysteresis Guard
;; (`certRelaxHAdmissible` in `MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean`):
;; `ZeroUlpExact (2)` relaxes whenever `h + hyst <= h-hi` (eliminating the non-monotone
;; `(750, 1000]` mbits dead zone), while `ArgmaxInvariant (1)` strictly enforces `h + hyst <= h-lo`.
(def (std-decoding-cert-relax-h-admissible?
       (cur-rank : :fixnum) (h-mbits : :fixnum)
       (h-lo : :fixnum := 1000) (h-hi : :fixnum := 3500) (hyst : :fixnum := 250)) => :boolean
  (if (fx>= cur-rank 2)
    (fx<= (fx+ h-mbits hyst) h-hi)
    (fx<= (fx+ h-mbits hyst) h-lo)))

;; Pure Lean-bound Certificate-Consistent Shortlist `B=1` Baseline Calibration Mode
;; (`stdDecodingB1T1CalMode` in `MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean`):
;; prevents transient full-vocab `ZeroUlpExact` `B=1` waves from inflating `t1-ms-ewma`
;; on shortlist-capable models and snaps immediately on the first warm shortlist `B=1` wave.
(def (std-decoding-b1-t1-calibration-mode
       (cold? : :boolean)
       (sl-capable? : :boolean)
       (df-sl? : :boolean)
       (sl-calibrated? : :boolean)
       (obs-count : :fixnum)) => :symbol
  (cond
    (cold? 'skip)
    ((and sl-capable? df-sl? (not sl-calibrated?)) 'seed)
    ((and sl-capable? (not df-sl?) (fx> obs-count 0)) 'skip)
    ((fx<= obs-count 0) 'seed)
    (else 'ewma)))

;; Pure Lean-bound Shortlist-Aware Double-Monotone In-RAM Coalesced `tau(B)` Priors
;; (`stdDecodingInramCoalInitTauMilli` in `MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean`):
;; preserves exact legacy priors when `shortlist-active? = #f` and aligns `B=2/4/8/16`
;; priors with `32K_SL` `B=1` speedup while keeping `4->8` quantum fill `<= 11800 bps`.
(def (std-decoding-inram-coal-init-tau-milli
       (shortlist-active? : :boolean)
       (lane : :fixnum)
       (width-bucket : :fixnum)) => :fixnum
  (if shortlist-active?
    (cond
      ((fx<= width-bucket 2)  (cond ((fx= lane 0) 1500) ((fx= lane 1) 1550) (else 1650)))
      ((fx<= width-bucket 4)  (cond ((fx= lane 0) 2250) ((fx= lane 1) 2350) (else 2550)))
      ((fx<= width-bucket 8)  (cond ((fx= lane 0) 2550) ((fx= lane 1) 2700) (else 3200)))
      (else                   (cond ((fx= lane 0) 3550) ((fx= lane 1) 3750) (else 4200))))
    (cond
      ((fx<= width-bucket 2)  (cond ((fx= lane 0) 1400) ((fx= lane 1) 1450) (else 1500)))
      ((fx<= width-bucket 4)  (cond ((fx= lane 0) 1550) ((fx= lane 1) 1680) (else 1850)))
      ((fx<= width-bucket 8)  (cond ((fx= lane 0) 1650) ((fx= lane 1) 1900) (else 2200)))
      (else                   (cond ((fx= lane 0) 3400) ((fx= lane 1) 3650) (else 3950))))))

;; Pure Lean-bound Zero-Lag Pre-Commit Silicon Entropy Sync & Exactly-Once Poll
;; (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean` Theorems 1-6):
;; ensures silicon entropy updates `live-h-ewma` and `cert-bridge` immediately after
;; GPU verify wait and strictly before `dflash-engine-commit-wave!` without double polling.
(def (std-decoding-precommit-entropy-sync-dispatch
       (has-sync-cb? : :boolean) (wave-executed? : :boolean)) => :boolean
  (and has-sync-cb? wave-executed?))

(def (std-decoding-postwave-entropy-poll-required?
       (polled-precommit? : :boolean)) => :boolean
  (not polled-precommit?))

;; Pure Lean-bound Calm-Accelerated Asymmetric Silicon Entropy EWMA (millibits)
;; (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean` Theorems 7-13):
;; - invalid/negative fails closed to `16000 mbits` (`16.0 bits`)
;; - first valid observation seeds directly
;; - high surprisal (`> 3500 mbits`) snaps upward in `0` waves (`max(prev, h)`)
;; - Tier-1 calm (`<= 1000 mbits`) decays at half-life `(prev + h) / 2` (2-wave recovery)
;; - Tier-2 prose (`1000 < h <= 3500`) smooths at `(3 * prev + h) / 4`.
(def (std-decoding-silicon-entropy-ewma-next-mbits
       (prev-valid? : :boolean) (sample-valid? : :boolean)
       (prev-mbits : :fixnum) (h-mbits : :fixnum)) => :fixnum
  (cond
    ((or (not sample-valid?) (fx< h-mbits 0)) 16000)
    ((not prev-valid?) h-mbits)
    ((fx> h-mbits 3500) (fxmax prev-mbits h-mbits))
    ((fx<= h-mbits 1000) (fxquotient (fx+ prev-mbits h-mbits) 2))
    (else (fxquotient (fx+ (fx* 3 prev-mbits) h-mbits) 4))))

;; Pure Lean-bound Jitter-Robust `B=1` `t1` Observation Filter & EWMA (microseconds)
;; (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean` Theorems 14-19):
;; preserves exact first-wave zero-hardcode seed (`obs == 0`) and `>3x` hard spike rejection
;; while clamping `1.5x..3x` transient swap/OS stutters to `[65%, 150%]` of `prev-us`.
(def (std-decoding-robust-t1-obs-us
       (prev-us : :fixnum) (raw-us : :fixnum) (obs-count : :fixnum)) => :fixnum
  (let ((p (fxmax 500 prev-us))
        (w (fxmax 500 raw-us)))
    (cond
      ((fx<= obs-count 0) w)
      ((fx> w (fx* 3 p)) p)
      (else
       (let ((lo (fxmax 500 (fxquotient (fx* p 65) 100)))
             (hi (fxquotient (fx* p 150) 100)))
         (fxmin hi (fxmax lo w)))))))

(def (std-decoding-next-t1-us-ewma
       (prev-us : :fixnum) (raw-us : :fixnum) (obs-count : :fixnum)) => :fixnum
  (let ((p (fxmax 500 prev-us))
        (w (fxmax 500 raw-us)))
    (cond
      ((fx<= obs-count 0) w)
      ((fx> w (fx* 3 p)) p)
      (else
       (let ((cw (std-decoding-robust-t1-obs-us p w obs-count)))
         (if (fx= obs-count 1)
           (fxquotient (fx+ p cw) 2)
           (fxquotient (fx+ (fx* 4 p) cw) 5)))))))

;; Pure Lean-bound Vectorized 4-Wide BF16 Grounding Dispatch Laws
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 1-6):
;; maps chunk row count `g` strictly onto `{1, 2, 4, 8}` (`NR = 2` -> `8` rows/TG
;; for `<= 4`; `NR = 1` -> `4` rows/TG for `8`) and admits 4-wide `ushort4`+`float4`
;; partition iff a compiled `v4` PSO exists and `K > 0` is divisible by `4`.
(def (std-decoding-bf16-ground-width-bucket (g : :fixnum)) => :fixnum
  (cond
    ((fx<= g 1) 1)
    ((fx<= g 2) 2)
    ((fx<= g 4) 4)
    (else 8)))

(def (std-decoding-bf16-ground-rows-per-tg (bucket : :fixnum)) => :fixnum
  (if (fx<= bucket 4) 8 4))

(def (std-decoding-bf16-v4-admissible? (has-v4-pso? : :boolean) (K : :fixnum)) => :boolean
  (and has-v4-pso? (fx> K 0) (fx= (fxmodulo K 4) 0)))

;; Pure Lean-bound Symmetric `direct-b1` Baseline ROI Accounting Law
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 7-11):
;; - Over-RAM (`inram-strided? = #f`): strict identity `raw-b1-us` (zero Over-RAM drift).
;; - In-RAM (`inram-strided? = #t`): adds bounded amortized `B=1` grounding cost
;;   `min(ground-unit-us, raw-b1-us / 4)` (`<= 1.25 * raw-b1-us`) so `SpeculativeRoiGate`
;;   compares `direct-b1` and speculative waves on symmetric end-to-end work.
(def (std-decoding-symmetric-roi-base-b1-us
       (inram-strided? : :boolean) (raw-b1-us : :fixnum) (ground-unit-us : :fixnum)) => :fixnum
  (let ((b (fxmax 0 raw-b1-us))
        (g (fxmax 0 ground-unit-us)))
    (if inram-strided?
      (fx+ b (fxmin g (fxquotient b 4)))
      b)))

;; Pure Lean-bound Async Stash-Cap Serial FIFO Flush Admissibility Law
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 12-13):
;; eliminates host-blocking stash-cap stalls (`0` host waits) whenever the target
;; queue is a single serial FIFO and `acc-idx` host writes drain first.
(def (std-decoding-async-stash-cap-flush-admissible?
       (real-mtap? : :boolean) (same-fifo-queue? : :boolean)
       (drained-before-acc-idx? : :boolean)
       (pending-stash : :fixnum) (stash-cap : :fixnum)) => :boolean
  (and real-mtap?
       same-fifo-queue?
       drained-before-acc-idx?
       (fx> stash-cap 0)
       (fx>= pending-stash stash-cap)))

;; Pure Lean-bound Adaptive Bounded Exponential In-RAM Eblk Backoff Law
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 14-20):
;; - Verified wave (`is-eblk? = #f`): resets `(0, 0, 0)` immediately.
;; - Blocked wave (`is-eblk? = #t`): trigger at `2` consecutive `eblk` waves,
;;   ramping pause `3 -> 6 -> 12` (`<= 12` bounded liveness ceiling).
(def (std-decoding-inram-eblk-backoff-next
       (is-eblk? : :boolean) (consec : :fixnum) (cur-pause : :fixnum))
  (if (not is-eblk?)
    (values 0 0 0)
    (let ((nc (fx+ (fxmax 0 consec) 1))
          (cp (fxmax 0 cur-pause)))
      (if (fx>= nc 2)
        (let ((np (fxmin 12 (fxmax 3 (fx* cp 2)))))
          (values 0 np np))
        (values nc 0 cp)))))

;; Pure integer basis-point ratio (`ratioBps` in Lean 4).
(def (decoding-ratio-bps (num : :fixnum) (den : :fixnum)) => :fixnum
  (if (fx<= den 0)
    999999
    (fxquotient (fx* num 10000) den)))

;; Pure `4 -> 8` quantum fill admission (`quantumStep4To8Admitted` in Lean 4):
;; admits stepping from `B = 4` to `B = 8` iff `tau(8)/tau(4) <= 1.18` (`11800 bps`).
(def (decoding-quantum-step-4-to-8-admitted? (b4-us : :fixnum) (b8-us : :fixnum)) => :boolean
  (fx<= (decoding-ratio-bps b8-us b4-us) +std-decoding-quantum-4to8-max-bps+))

;; Pure EAGLE-3 / EAGLE-4 0-regret Shannon renewal-reward tree width governor
;; (`eagleAdaptiveTreeWidth` in Lean 4, Theorems 12-13):
;; collapses strictly to `B = 1` whenever `E[N(2)] <= tau(2)`, and bounds width
;; within `[1, min(max-draft-width, hw-cap)]`.
(def (eagle-adaptive-tree-width
       (exp-tokens-b2-milli : :fixnum)
       (tau2-milli : :fixnum)
       (desired-width : :fixnum)
       (max-draft-width : :fixnum)
       (hw-cap : :fixnum)) => :fixnum
  (let ((cap (fxmin max-draft-width hw-cap)))
    (cond
      ((fx<= cap 1) 1)
      ((fx<= exp-tokens-b2-milli tau2-milli) 1)
      (else (fxmax 2 (fxmin cap desired-width))))))

;; Pure Shannon/BPAT renewal-reward admission: admits speculative wave iff
;; expected committed tokens per wave strictly exceeds relative wave cost `tau(B)`.
(def (bpat-renewal-reward-admits?
       (exp-tokens-milli : :fixnum)
       (tau-milli : :fixnum)
       (margin-milli : :fixnum := 0)) => :boolean
  (fx> exp-tokens-milli (fx+ tau-milli (fxmax 0 margin-milli))))

;; Pure Jacobi fixed-point lookahead window sizing (0-regret bounded in `[1, cap]`).
(def (jacobi-adaptive-window-width
       (ngram-hit-len : :fixnum)
       (accept-streak : :fixnum)
       (hw-cap : :fixnum)) => :fixnum
  (let ((cap (fxmax 1 (fxmin 16 hw-cap))))
    (cond
      ((fx<= ngram-hit-len 0) 1)
      ((fx>= accept-streak 2) (fxmin cap (fx+ 1 ngram-hit-len)))
      (else (fxmin (fxmin 8 cap) (fx+ 1 ngram-hit-len))))))

;; Canonical POO Prototypes for Standard Exact Decoding Algorithms (all validated fail-closed).
(.def (BpatGovernorDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'bpat-governor
  paper-family:      'shannon-bpat
  owner-plane:       'std
  verification-mode: 'governor
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  admits?:           bpat-renewal-reward-admits?
  step-4-to-8?:      decoding-quantum-step-4-to-8-admitted?
  quantum-ratio-bps: std-decoding-adaptive-quantum-ratio-bps
  quantum-fill:      std-decoding-quantum-fill-width
  roi-observe-admit?: std-decoding-roi-observe-admissible?
  mi-union-cap-pct:  std-decoding-mi-preserving-union-cap-pct
  cert-relax-dwell:  std-decoding-cert-relax-dwell-threshold
  b1-t1-cal-mode:    std-decoding-b1-t1-calibration-mode
  precommit-sync?:   std-decoding-precommit-entropy-sync-dispatch
  entropy-ewma-next: std-decoding-silicon-entropy-ewma-next-mbits
  robust-t1-us:      std-decoding-robust-t1-obs-us
  symmetric-roi-b1:  std-decoding-symmetric-roi-base-b1-us
  eblk-backoff-next: std-decoding-inram-eblk-backoff-next)

(.def (DflashDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'dflash
  paper-family:      'block-diffusion
  owner-plane:       'std
  verification-mode: 'block-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  initial-active-block-size: (lambda ((eff-blk : :fixnum)) (if (fx>= eff-blk 8) 8 4))
  step-4-to-8?:      decoding-quantum-step-4-to-8-admitted?
  unbiased-b2-cal:   std-decoding-unbiased-b2-cal-q16
  quantum-fill:      std-decoding-quantum-fill-width
  prefetch-admit?:   std-decoding-prefetch-launch-admissible?
  roi-observe-admit?: std-decoding-roi-observe-admissible?
  horizon-saturated?: std-decoding-horizon-saturated?
  b1-t1-cal-mode:    std-decoding-b1-t1-calibration-mode
  inram-tau-milli:   std-decoding-inram-coal-init-tau-milli
  precommit-sync?:   std-decoding-precommit-entropy-sync-dispatch
  bf16-width-bucket: std-decoding-bf16-ground-width-bucket
  bf16-v4-admit?:    std-decoding-bf16-v4-admissible?
  symmetric-roi-b1:  std-decoding-symmetric-roi-base-b1-us
  async-stash-cap?:  std-decoding-async-stash-cap-flush-admissible?
  eblk-backoff-next: std-decoding-inram-eblk-backoff-next)

(.def (Eagle3DecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'eagle3
  paper-family:      'feature-tree-drafter
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  tap-layer-count:   3
  select-width:      eagle-adaptive-tree-width)

;; EAGLE-4 extends EAGLE-3 via open-recursive POO inheritance (wider adaptive multi-branch tree).
(.def (Eagle4DecodingProto. self [Eagle3DecodingProto.])
  algorithm-id:      'eagle4
  paper-family:      'scalable-feature-tree-drafter
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   32
  adaptive-depth?:   #t
  select-width:      eagle-adaptive-tree-width)

(.def (JacobiDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'jacobi
  paper-family:      'fixed-point-jacobi
  owner-plane:       'std
  verification-mode: 'fixed-point-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  select-width:      jacobi-adaptive-window-width)

(def (canonical-std-decoding-specs)
  (list DflashDecodingProto.
        Eagle3DecodingProto.
        Eagle4DecodingProto.
        JacobiDecodingProto.
        BpatGovernorDecodingProto.))

(for-each validate-decoding-algorithm! (canonical-std-decoding-specs))
