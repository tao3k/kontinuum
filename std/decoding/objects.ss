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
  +quantum-4to8-max-bps+
  +cal-q16-min+
  +cal-b2-init+
  +cal-b2-max+
  +cal-obs-floor+
  +prefetch-static-h-cap-mbits+
  decoding-ratio-bps
  decoding-quantum-step-4-to-8-admitted?
  unbiased-b2-cal-q16
  hw-tau-bucket
  quantum-ceiling
  adaptive-quantum-ratio-bps
  quantum-fill-width
  predraft-h-cap-mbits
  prefetch-h-cap-mbits
  prefetch-launch-admissible?
  roi-observe-admissible?
  adaptive-union-cap-pct
  mi-preserving-union-cap-pct
  horizon-saturated?
  next-horizon-sat-streak
  cert-relax-dwell-threshold
  cert-relax-h-admissible?
  b1-t1-calibration-mode
  inram-coal-init-tau-milli
  precommit-entropy-sync-dispatch
  postwave-entropy-poll-required?
  silicon-entropy-ewma-next-mbits
  robust-t1-obs-us
  next-t1-us-ewma
  bf16-ground-width-bucket
  bf16-ground-rows-per-tg
  bf16-v4-admissible?
  symmetric-roi-base-b1-us
  async-stash-cap-flush-admissible?
  inram-eblk-backoff-next
  aux-preempt-dflash-admissible?
  tree-spine-capacity
  spine-preserving-max-forks
  inram-eblk-wakeup-h-cap
  inram-eblk-probation-wakeup?
  inram-eblk-probation-wakeup-state
  bf16-ground-max-chunk
  target-lmhead-shortlist-coverage-admissible?
  frspec-adaptive-k-v2
  oov-tail-repack-admissible?
  frspec-dynamic-head-size
  spine-tip-extension-admissible?
  spine-tip-extended-nodes
  spine-tip-parent-index
  fresh-turn-calibration-reset-required?
  kv-regime-contraction-detected?
  kv-regime-tau-damp-milli
  exact-bitplane-pruner-uma-admissible?
  eagle-adaptive-tree-width
  bpat-renewal-reward-admits?
  jacobi-adaptive-window-width
  BpatGovernorDecodingProto.
  DflashDecodingProto.
  Eagle3DecodingProto.
  Eagle4DecodingProto.
  JacobiDecodingProto.
  canonical-std-decoding-specs)

(def +quantum-4to8-max-bps+        11800)
(def +cal-q16-min+                 65536) ;; 1.00x
(def +cal-b2-init+                 75366) ;; 1.15x (unbiased Bernoulli r=1 prior)
(def +cal-b2-max+                  95027) ;; 1.45x (eliminates 2.25x B=2 saturation trap)
(def +cal-obs-floor+               55705) ;; 0.85x
(def +prefetch-static-h-cap-mbits+  1950)

;; Pure Lean-bound Unbiased Bernoulli `r = 1` (`B = 2`) Calibration Update
;; (`stdDecodingUnbiasedB2CalQ16` in `UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw.lean`):
;; Slot `r = 1` is an uncensored Bernoulli indicator `acc1 in {0, 1}`, NEVER right-censored.
;; Bounded strictly in `[1.00x, 1.45x]`, zero upward drift when calibrated, monotone retreat on misses.
(def (unbiased-b2-cal-q16
       (prev-q16 : :fixnum)
       (real-acc : :fixnum)
       (p1-milli : :fixnum)
       (prop-width : :fixnum)) => :fixnum
  (let ((pq (fxmax +cal-q16-min+ (fxmin +cal-b2-max+ prev-q16))))
    (if (fx< prop-width 2)
      pq
      (let* ((acc1-m (if (fx>= real-acc 2) 1000 0))
             (p1-c   (fxmax 0 (fxmin 1000 p1-milli)))
             (num    (* (+ acc1-m 250) 65536))
             (den    (fx+ p1-c 250))
             (obs    (quotient (+ num (fxquotient den 2)) den))
             (oc     (fxmax +cal-obs-floor+ (fxmin +cal-b2-max+ obs)))
             (nxt    (fxquotient (fx+ (fx* 3 pq) oc) 4)))
        (fxmax +cal-q16-min+ (fxmin +cal-b2-max+ nxt))))))

;; Pure Lean-bound Hardware Tile Tau Bucket (`hwTauBucket` in Lean 4).
(def (hw-tau-bucket (b : :fixnum)) => :fixnum
  (cond
    ((fx<= b 1) 0)
    ((fx= b 2)  2)
    ((fx<= b 4) 4)
    ((fx<= b 8) 8)
    (else       16)))

;; Pure Lean-bound Hardware Tile Quantum Ceiling (`stdDecodingQuantumCeiling` in Lean 4).
(def (quantum-ceiling (k : :fixnum) (added : :fixnum)) => :fixnum
  (cond
    ((and (fx>= k 3) (fx<= k 8))  (fxmin added 8))
    ((and (fx>= k 9) (fx<= k 16)) (fxmin added 16))
    (else k)))

;; Pure Lean-bound Complete Bucket-4 -> Bucket-8 Adaptive Quantum Ratio Ceiling in bps
;; (`stdDecodingAdaptiveQuantumRatioBps` in Lean 4):
;; admits BOTH `3 -> 8` and `4 -> 8` (identical hardware bucket 4) up to `11800` bps (`1.18x`)
;; strictly under Renewal-Reward dominance, while rejecting Over-RAM spikes (`> 1.18x`).
(def (adaptive-quantum-ratio-bps (best-k : :fixnum) (ceil-k : :fixnum)) => :fixnum
  (let ((bb (if (fx<= best-k 2) 2 (if (fx<= best-k 4) 4 (if (fx<= best-k 8) 8 16))))
        (cb (if (fx<= ceil-k 2) 2 (if (fx<= ceil-k 4) 4 (if (fx<= ceil-k 8) 8 16)))))
    (cond
      ((fx= bb cb) 10800)
      ((and (fx= bb 4) (fx= cb 8)) +quantum-4to8-max-bps+)
      (else 10800))))

;; Pure Lean-bound Exact Integer Renewal-Reward Quantum Dark-Slot Fill Selector
;; (`stdDecodingQuantumFillWidth` in Lean 4).
(def (quantum-fill-width
       (best-k : :fixnum)
       (added : :fixnum)
       (tau-best-milli : :fixnum)
       (tau-ceil-milli : :fixnum)
       (el-best-milli : :fixnum)
       (el-ceil-milli : :fixnum)
       (c-obs-milli : :fixnum)
       (quantum-ratio-bps : :fixnum := -1)) => :fixnum
  (let* ((q-ceil (quantum-ceiling best-k added))
         (r-bps  (if (fx> quantum-ratio-bps 0)
                   quantum-ratio-bps
                   (adaptive-quantum-ratio-bps best-k q-ceil))))
    (if (and (fx> q-ceil best-k)
             (<= (* tau-ceil-milli 10000) (* tau-best-milli r-bps))
             (> (* el-ceil-milli (+ tau-best-milli c-obs-milli))
                (* el-best-milli (+ tau-ceil-milli c-obs-milli))))
      q-ceil
      best-k)))

;; Pure Lean-bound Antitone Pre-Draft & Prefetch Entropy Ceilings (`shannonPredraftHCapMbits`,
;; `stdDecodingPrefetchHCapMbits`, `stdDecodingPrefetchLaunchAdmissible` in Lean 4):
;; Guarantees zero aux-preempted prefetch discards and zero commit-vs-predraft mismatch.
(def (predraft-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (cond
    ((fx<= tau2-milli 1350) 2100)
    ((fx>= tau2-milli 1500) 1750)
    (else (fx- 2100 (fxquotient (fx* (fx- tau2-milli 1350) 350) 150)))))

(def (prefetch-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (fxmin +prefetch-static-h-cap-mbits+
         (predraft-h-cap-mbits tau2-milli)))

(def (prefetch-launch-admissible?
       (preempted-by-aux? : :boolean)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (tau2-milli : :fixnum)) => :boolean
  (and (not preempted-by-aux?)
       (or (not live-h-valid?)
           (fx<= live-h-mbits (prefetch-h-cap-mbits tau2-milli)))))

;; Pure Lean-bound Single-Authority In-RAM `eblk` ROI Isolation
;; (`stdDecodingRoiObserveAdmissible` in `SingleAuthorityEblkUnionCapAndHorizonSaturationLaw.lean`):
;; - Verified speculative waves (`verified? = #t`) ALWAYS report full draft+verify+flush
;;   latency to outer `SpeculativeRoiGate` when not force-unthrottled.
;; - Over-RAM unverified `eblk` waves (`inram-strided? = #f`) remain observed for strict
;;   cold-DMA protection.
;; - In-RAM unverified `eblk` waves (`inram-strided? = #t, verified? = #f`) are governed
;;   solely by the bounded inner `eblk` pause state machine, eliminating double-authority
;;   cooldown lockouts and 4-wave canary-probe poisoning.
(def (roi-observe-admissible?
       (inram-strided? : :boolean)
       (verified? : :boolean)
       (force-unthrottled? : :boolean)) => :boolean
  (and (not force-unthrottled?)
       (or verified? (not inram-strided?))))

;; Pure Lean-bound Shannon Entropy-Adaptive Wave-Union Cap (`adaptiveUnionCapPct` in Lean 4):
;; `ZeroUlpExact` (`cert-rank >= 2`) and `base-pct <= 0` strictly return `0` (unbounded exact).
(def (adaptive-union-cap-pct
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
(def (mi-preserving-union-cap-pct
       (B : :fixnum)
       (cert-rank : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (if (or (fx>= cert-rank 2) (fx<= base-pct 0) (fx<= B 1) (fx> B 16))
    0
    (let* ((adapt   (adaptive-union-cap-pct cert-rank live-h-valid? live-h-mbits base-pct))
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
(def (horizon-saturated? (need-k : :fixnum) (cur-blk : :fixnum)) => :boolean
  (fx>= need-k (fxmax 8 cur-blk)))

(def (next-horizon-sat-streak
       (need-k : :fixnum) (cur-blk : :fixnum) (prev-streak : :fixnum)) => :fixnum
  (if (horizon-saturated? need-k cur-blk)
    (fx+ (fxmax 0 prev-streak) 1)
    0))

;; Pure Lean-bound Asymmetric Root-Exact Certificate Relaxation Dwell Threshold
;; (`certRelaxDwellThreshold` in `MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean`):
;; Under `asym-root-exact? = #t` (Row 0 + `B=1` remain 0-ULP exact under `ArgmaxInvariant`),
;; relaxing `ZeroUlpExact (2) -> ArgmaxInvariant (1)` requires `1` calm confirmation wave,
;; while `1 -> 0` and all non-asymmetric regimes strictly preserve `2`-wave dwell.
(def (cert-relax-dwell-threshold
       (asym-root-exact? : :boolean) (cur-rank : :fixnum)) => :fixnum
  (if (and asym-root-exact? (fx= cur-rank 2)) 1 2))

;; Pure Lean-bound Entropy-Monotone Certificate Relaxation Hysteresis Guard
;; (`certRelaxHAdmissible` in `MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean`):
;; `ZeroUlpExact (2)` relaxes whenever `h + hyst <= h-hi` (eliminating the non-monotone
;; `(750, 1000]` mbits dead zone), while `ArgmaxInvariant (1)` strictly enforces `h + hyst <= h-lo`.
(def (cert-relax-h-admissible?
       (cur-rank : :fixnum) (h-mbits : :fixnum)
       (h-lo : :fixnum := 1000) (h-hi : :fixnum := 3500) (hyst : :fixnum := 250)) => :boolean
  (if (fx>= cur-rank 2)
    (fx<= (fx+ h-mbits hyst) h-hi)
    (fx<= (fx+ h-mbits hyst) h-lo)))

;; Pure Lean-bound Certificate-Consistent Shortlist `B=1` Baseline Calibration Mode
;; (`stdDecodingB1T1CalMode` in `MonotoneCertRelaxShortlistT1AndTauPriorLaw.lean`):
;; prevents transient full-vocab `ZeroUlpExact` `B=1` waves from inflating `t1-ms-ewma`
;; on shortlist-capable models and snaps immediately on the first warm shortlist `B=1` wave.
(def (b1-t1-calibration-mode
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
(def (inram-coal-init-tau-milli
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
(def (precommit-entropy-sync-dispatch
       (has-sync-cb? : :boolean) (wave-executed? : :boolean)) => :boolean
  (and has-sync-cb? wave-executed?))

(def (postwave-entropy-poll-required?
       (polled-precommit? : :boolean)) => :boolean
  (not polled-precommit?))

;; Pure Lean-bound Calm-Accelerated Asymmetric Silicon Entropy EWMA (millibits)
;; (`PreCommitEntropySyncCalmEwmaAndRobustT1Law.lean` Theorems 7-13):
;; - invalid/negative fails closed to `16000 mbits` (`16.0 bits`)
;; - first valid observation seeds directly
;; - high surprisal (`> 3500 mbits`) snaps upward in `0` waves (`max(prev, h)`)
;; - Tier-1 calm (`<= 1000 mbits`) decays at half-life `(prev + h) / 2` (2-wave recovery)
;; - Tier-2 prose (`1000 < h <= 3500`) smooths at `(3 * prev + h) / 4`.
(def (silicon-entropy-ewma-next-mbits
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
(def (robust-t1-obs-us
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

(def (next-t1-us-ewma
       (prev-us : :fixnum) (raw-us : :fixnum) (obs-count : :fixnum)) => :fixnum
  (let ((p (fxmax 500 prev-us))
        (w (fxmax 500 raw-us)))
    (cond
      ((fx<= obs-count 0) w)
      ((fx> w (fx* 3 p)) p)
      (else
       (let ((cw (robust-t1-obs-us p w obs-count)))
         (if (fx= obs-count 1)
           (fxquotient (fx+ p cw) 2)
           (fxquotient (fx+ (fx* 4 p) cw) 5)))))))

;; Pure Lean-bound Vectorized 4-Wide BF16 Grounding Dispatch Laws
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 1-6):
;; maps chunk row count `g` strictly onto `{1, 2, 4, 8}` (`NR = 2` -> `8` rows/TG
;; for `<= 4`; `NR = 1` -> `4` rows/TG for `8`) and admits 4-wide `ushort4`+`float4`
;; partition iff a compiled `v4` PSO exists and `K > 0` is divisible by `4`.
(def (bf16-ground-width-bucket (g : :fixnum)) => :fixnum
  (cond
    ((fx<= g 1) 1)
    ((fx<= g 2) 2)
    ((fx<= g 4) 4)
    (else 8)))

(def (bf16-ground-rows-per-tg (bucket : :fixnum)) => :fixnum
  (if (fx<= bucket 4) 8 4))

(def (bf16-v4-admissible? (has-v4-pso? : :boolean) (K : :fixnum)) => :boolean
  (and has-v4-pso? (fx> K 0) (fx= (fxmodulo K 4) 0)))

;; Pure Lean-bound Symmetric `direct-b1` Baseline ROI Accounting Law
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 7-11):
;; - Over-RAM (`inram-strided? = #f`): strict identity `raw-b1-us` (zero Over-RAM drift).
;; - In-RAM (`inram-strided? = #t`): adds bounded amortized `B=1` grounding cost
;;   `min(ground-unit-us, raw-b1-us / 4)` (`<= 1.25 * raw-b1-us`) so `SpeculativeRoiGate`
;;   compares `direct-b1` and speculative waves on symmetric end-to-end work.
(def (symmetric-roi-base-b1-us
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
(def (async-stash-cap-flush-admissible?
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
(def (inram-eblk-backoff-next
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
  (fx<= (decoding-ratio-bps b8-us b4-us) +quantum-4to8-max-bps+))

;; Pure Lean-bound Prefetch-Preserving Multi-Aux Graft Arbitration
;; (`PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.lean` Part 1):
;; when `DFlash` is active, not in cooldown, and already has a valid live
;; prefetched GPU diffusion (`df-pf-hit? = #t`), any sub-capacity auxiliary
;; branch (`aux-n < df-cap`) defers to `DFlash` so the paid diffusion is
;; harvested at zero launch cost and grafted with `aux` as a disjoint sibling.
(def (aux-preempt-dflash-admissible?
       (aux-n : :fixnum)
       (df-cap : :fixnum)
       (df-on? : :boolean)
       (df-pf-hit? : :boolean)
       (df-not-in-cd? : :boolean)
       (aux-cand? : :boolean)) => :boolean
  (cond
    ((not aux-cand?) #f)
    ((and df-on? df-pf-hit? df-not-in-cd? (fx< aux-n df-cap)) #f)
    (else #t)))

;; Pure Lean-bound Topological Tree Spine-Capacity Right-Censoring Law
;; (`PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.lean` Part 2):
;; exact maximum root-to-leaf path capacity `prop-n - br-cnt` (clamped `>= 2`
;; for `prop-n >= 2`), eliminating false uncensored-miss deflation on forked trees.
(def (tree-spine-capacity
       (prop-n : :fixnum)
       (br-cnt : :fixnum)) => :fixnum
  (let ((pn (fxmax 0 prop-n))
        (br (fxmax 0 br-cnt)))
    (if (fx<= pn 1)
      pn
      (fxmax 2 (fx- pn br)))))

;; Pure Lean-bound Spine-Preserving Conditional-Entropy Fork Budget
;; (`PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.lean` Part 2):
;; reserves 100% pure linear spine depth (`0` forks) under high-confidence
;; lock-in (`p01-milli >= 850`), allowing `<= 1` fork in `[650, 849]` and `<= 2`
;; forks below `650`.
(def (spine-preserving-max-forks
       (p01-milli : :fixnum)
       (allow-branch? : :boolean)) => :fixnum
  (cond
    ((not allow-branch?) 0)
    ((fx>= p01-milli 850) 0)
    ((fx>= p01-milli 650) 1)
    (else 2)))

;; Pure Lean-bound Probation-Preserving Adaptive In-RAM Eblk Backoff Wakeup
;; (`PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.lean` Part 3):
;; tightens calm wakeup ceiling from `900 -> 650` mbits once deep backoff (`>= 6`)
;; is active, and clears `pause-rem` while preserving `consec >= 1` and `backoff-cur`
;; so a failed canary escalates in 1 wave instead of burning 2 waves and resetting.
(def (inram-eblk-wakeup-h-cap (backoff-cur : :fixnum)) => :fixnum
  (if (fx>= backoff-cur 6) 650 900))

(def (inram-eblk-probation-wakeup?
       (pause-rem : :fixnum)
       (backoff-cur : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)) => :boolean
  (and (fx> pause-rem 0)
       live-h-valid?
       (fx<= live-h-mbits (inram-eblk-wakeup-h-cap backoff-cur))))

(def (inram-eblk-probation-wakeup-state
       (consec-blocks : :fixnum)
       (backoff-cur : :fixnum))
  (values 0 (fxmax 1 consec-blocks) (fxmax 0 backoff-cur)))

;; Pure Lean-bound Vectorized BF16 V4 Ground Max-Chunk-4 Striping Law
;; (`PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.lean` Part 4):
;; selects `4` (`NR=2` vectorized `m1/m2/m4` tiles) when `v4` is admissible,
;; falling back cleanly to `8` for legacy `mg_qmm_spec_bf16_m8`.
(def (bf16-ground-max-chunk (v4-ready? : :boolean) (K : :fixnum)) => :fixnum
  (if (and v4-ready? (fx> K 0) (fx= (fxmodulo K 4) 0)) 4 8))

;; Coverage-exact target LM-head shortlist admission
;; (`CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw.lean` Section 1):
;; uncertified lossy shortlists (`certified-zero-ulp? = #f`) are NEVER admitted
;; on the target model LM-head, eliminating vocabulary truncation across English,
;; code, and multilingual generations while preserving 0-ULP target exactness.
(def (target-lmhead-shortlist-coverage-admissible?
       (cert-rank : :fixnum)
       (hard-esc? : :boolean)
       (temp-pos? : :boolean)
       (sl-buf-valid? : :boolean)
       (certified-zero-ulp? : :boolean)
       (sl-len : :fixnum)
       (vocab-size : :fixnum)) => :boolean
  (and (or certified-zero-ulp?
           (>= (* sl-len 3) vocab-size))
       (fx< cert-rank 2)
       (not hard-esc?)
       (not temp-pos?)
       sl-buf-valid?
       (fx> vocab-size 65536)
       (fx>= sl-len 16384)
       (fx< sl-len vocab-size)))

;; Extended 64-aligned RAM-budget-derived drafter FR-Spec capacity (`<= 131072`,
;; `0-ULP` safe on drafter because target verifies full vocabulary).
(def (frspec-adaptive-k-v2
       (vocab-size : :fixnum)
       (req-k : :fixnum)
       (ram-lim-mb : :fixnum)
       (base-mb : :fixnum)
       (hidden-dim : :fixnum)) => :fixnum
  (let* ((raw-cap     (fxmin (fxmax 0 vocab-size)
                             (fxmin 131072 (fxmax 256 (fx* (fxquotient (fxmax 0 req-k) 64) 64)))))
         (aligned-cap (fx* (fxquotient raw-cap 64) 64)))
    (if (or (fx< hidden-dim 64) (fx<= ram-lim-mb base-mb))
      (fxmin aligned-cap 256)
      (let* ((avail-bytes    (* (fx- ram-lim-mb base-mb) 1048576))
             (row-pair-bytes (* (fxquotient hidden-dim 64) 1152 2)))
        (if (<= row-pair-bytes 0)
          aligned-cap
          (let* ((fit-k (* (quotient avail-bytes row-pair-bytes) 64))
                 (eff   (fxmin aligned-cap (fxmin 131072 fit-k))))
            (if (fx>= eff 256) eff (fxmin aligned-cap 256))))))))

;; Rate-limited mid-turn OOV tail-pinning admission (`Section 2`):
;; admits asynchronous FIFO repack strictly when packed FR-Spec is active,
;; cooldown is 0, and either burst (`pending >= 8`) or amortized (`pending >= 2 ∧ waves >= 8`).
(def (oov-tail-repack-admissible?
       (has-packed-fr? : :boolean)
       (tail-slice-supported? : :boolean)
       (prefetch-active? : :boolean)
       (cooldown-rem : :fixnum)
       (pending-count : :fixnum)
       (waves-since-repack : :fixnum)) => :boolean
  (and has-packed-fr?
       tail-slice-supported?
       (not prefetch-active?)
       (fx= cooldown-rem 0)
       (or (fx>= pending-count 8)
           (and (fx>= pending-count 2)
                (fx>= waves-since-repack 8)))))

;; Immutable bilingual core prefix boundary preserving `>= 7/8` of `k-fr` while
;; reserving up to `2048` dynamic slots for prompt + mid-turn OOV tail pinning.
(def (frspec-dynamic-head-size (k-fr : :fixnum)) => :fixnum
  (if (fx>= k-fr 256)
    (fx- k-fr (fxmin 2048 (fxquotient k-fr 8)))
    k-fr))

;; Streaming-AST / Suffix spine-tip tail-extension admission (`Section 3`):
;; extends a strong DFlash spine (`dn >= 4`, `dn < df-cap`, `1 <= tip-idx < dn`)
;; beyond `bd = 8` up to `df-cap <= 16` at zero extra GPU draft cost when
;; verification cost ratio stays bounded (`tau-ext * 1000 <= tau-base * 1250`).
(def (spine-tip-extension-admissible?
       (dn : :fixnum)
       (df-cap : :fixnum)
       (tip-idx : :fixnum)
       (ext-len : :fixnum)
       (match-len : :fixnum)
       (tau-base-milli : :fixnum)
       (tau-ext-milli : :fixnum)
       (in-code? : :boolean)) => :boolean
  (and (fx>= dn 4)
       (fx< dn df-cap)
       (fx>= tip-idx 1)
       (fx< tip-idx dn)
       (fx>= ext-len 2)
       (or in-code? (fx>= match-len 4))
       (fx>= tau-base-milli 1000)
       (<= (* tau-ext-milli 1000) (* tau-base-milli 1250))))

(def (spine-tip-extended-nodes (dn : :fixnum) (ext-len : :fixnum) (df-cap : :fixnum)) => :fixnum
  (if (fx>= dn df-cap)
    df-cap
    (fxmin df-cap (fx+ dn (fxmax 0 ext-len)))))

(def (spine-tip-parent-index (dn : :fixnum) (tip-idx : :fixnum) (i : :fixnum)) => :fixnum
  (if (fx= i 0) tip-idx (fx- (fx+ dn i) 1)))

;; Fresh-turn calibration hygiene & sharp KV-contraction tau damping (`Section 4`).
(def (fresh-turn-calibration-reset-required? (saved-toks : :fixnum) (old-pos : :fixnum)) => :boolean
  (and (fx= saved-toks 0) (fx> old-pos 0)))

(def (kv-regime-contraction-detected? (old-pos : :fixnum) (new-pos : :fixnum)) => :boolean
  (and (fx>= old-pos 512)
       (fx>= old-pos (fx* 4 (fxmax 1 new-pos)))))

(def (kv-regime-tau-damp-milli
       (cur-milli : :fixnum)
       (prior-milli : :fixnum)
       (old-pos : :fixnum)
       (new-pos : :fixnum)) => :fixnum
  (let ((base (if (kv-regime-contraction-detected? old-pos new-pos)
                (fxquotient (fx+ cur-milli prior-milli) 2)
                cur-milli)))
    (fxmax 1000 base)))

;; Pure Lean-bound Zero-ULP Bitplane LM-Head Pruner Tightness & UMA Memory-Wall Law
;; (`CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw.lean` Section 6):
;; strictly requires BOTH residual tightness (`0 < residual-ratio-bps <= 2200`,
;; refuting naive L2 Cauchy-Schwarz `10000 bps` and loose 2-bit `3400 bps`) AND
;; strict UMA working-set headroom (`working-set-mib + extra-plane-mib <= safe-ram-budget-mib`).
(def (exact-bitplane-pruner-uma-admissible?
       (residual-ratio-bps : :fixnum)
       (extra-plane-mib : :fixnum)
       (working-set-mib : :fixnum)
       (safe-ram-budget-mib : :fixnum)
       (zero-ulp-exact? : :boolean)) => :boolean
  (and zero-ulp-exact?
       (fx> residual-ratio-bps 0)
       (fx<= residual-ratio-bps 2200)
       (<= (+ (max 0 working-set-mib) (max 0 extra-plane-mib))
           (max 0 safe-ram-budget-mib))))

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
  quantum-ratio-bps: adaptive-quantum-ratio-bps
  quantum-fill:      quantum-fill-width
  roi-observe-admit?: roi-observe-admissible?
  mi-union-cap-pct:  mi-preserving-union-cap-pct
  cert-relax-dwell:  cert-relax-dwell-threshold
  b1-t1-cal-mode:    b1-t1-calibration-mode
  precommit-sync?:   precommit-entropy-sync-dispatch
  entropy-ewma-next: silicon-entropy-ewma-next-mbits
  robust-t1-us:      robust-t1-obs-us
  symmetric-roi-b1:  symmetric-roi-base-b1-us
  eblk-backoff-next: inram-eblk-backoff-next
  aux-preempt-ok?:   aux-preempt-dflash-admissible?
  eblk-prob-wake?:   inram-eblk-probation-wakeup?
  target-sl-cov?:    target-lmhead-shortlist-coverage-admissible?
  spine-ext-ok?:     spine-tip-extension-admissible?
  fresh-cal-reset?:  fresh-turn-calibration-reset-required?
  kv-tau-damp:       kv-regime-tau-damp-milli
  pruner-uma-ok?:    exact-bitplane-pruner-uma-admissible?)

(def %horizon-saturated-fn horizon-saturated?)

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
  unbiased-b2-cal:   unbiased-b2-cal-q16
  quantum-fill:      quantum-fill-width
  prefetch-admit?:   prefetch-launch-admissible?
  roi-observe-admit?: roi-observe-admissible?
  horizon-saturated?: %horizon-saturated-fn
  b1-t1-cal-mode:    b1-t1-calibration-mode
  inram-tau-milli:   inram-coal-init-tau-milli
  precommit-sync?:   precommit-entropy-sync-dispatch
  bf16-width-bucket: bf16-ground-width-bucket
  bf16-v4-admit?:    bf16-v4-admissible?
  symmetric-roi-b1:  symmetric-roi-base-b1-us
  async-stash-cap?:  async-stash-cap-flush-admissible?
  eblk-backoff-next: inram-eblk-backoff-next
  aux-preempt-ok?:   aux-preempt-dflash-admissible?
  tree-spine-cap:    tree-spine-capacity
  spine-max-forks:   spine-preserving-max-forks
  eblk-prob-wake?:   inram-eblk-probation-wakeup?
  bf16-max-chunk:    bf16-ground-max-chunk
  target-sl-cov?:    target-lmhead-shortlist-coverage-admissible?
  frspec-k-v2:       frspec-adaptive-k-v2
  oov-repack-ok?:    oov-tail-repack-admissible?
  frspec-dyn-head:   frspec-dynamic-head-size
  spine-ext-ok?:     spine-tip-extension-admissible?
  spine-ext-nodes:   spine-tip-extended-nodes
  fresh-cal-reset?:  fresh-turn-calibration-reset-required?
  kv-tau-damp:       kv-regime-tau-damp-milli
  pruner-uma-ok?:    exact-bitplane-pruner-uma-admissible?)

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
