;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Core Std.Decoding rate-distortion, shortlist, and adaptive-horizon laws.

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/protocols/decoding-contract
        "types.ss"
        "rules.ss"
        "funcs.ss"
        "syntax.ss")

(export #t)

(declare (block) (standard-bindings) (extended-bindings))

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
  (let ((pq (clamp-fx prev-q16 +cal-q16-min+ +cal-b2-max+)))
    (if (fx< prop-width 2)
      pq
      (let* ((acc1-m (if (fx>= real-acc 2) 1000 0))
             (p1-c   (clamp-fx p1-milli 0 1000))
             (num    (* (+ acc1-m 250) 65536))
             (den    (fx+ p1-c 250))
             (obs    (quotient (+ num (fxquotient den 2)) den))
             (oc     (clamp-fx obs +cal-obs-floor+ +cal-b2-max+))
             (nxt    (ewma-step-fx pq oc 3 4)))
        (clamp-fx nxt +cal-q16-min+ +cal-b2-max+)))))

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
             (renewal-reward-dominates?
               el-ceil-milli (fx+ tau-ceil-milli c-obs-milli)
               el-best-milli (fx+ tau-best-milli c-obs-milli)))
      q-ceil
      best-k)))

;; Pure Lean-bound Antitone Pre-Draft & Prefetch Entropy Ceilings (`shannonPredraftHCapMbits`,
;; `stdDecodingPrefetchHCapMbits`, `stdDecodingPrefetchLaunchAdmissible` in Lean 4):
;; Authored via declarative `decoding-law` & `decoding-gate-chain` (zero sealed leakage, clamped tunables).
(decoding-law predraft-h-cap-mbits
  stage:      gate
  law:        'UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw.shannonPredraftHCapMbits
  invariants: '(antitone-in-tau2 bounded-range lossless-0ulp)
  sealed:     ((tau2-lo-milli 1350)
               (tau2-hi-milli 1500))
  tunable:    ((h-calm-mbits  2100 (1600 2400) mbits)
               (h-steep-mbits 1750 (1400 2000) mbits))
  inputs:     ((tau2-milli : :fixnum))
  output:     :fixnum
  body:
    (lerp-antitone-fx tau2-milli tau2-lo-milli tau2-hi-milli h-calm-mbits h-steep-mbits))

(decoding-law prefetch-h-cap-mbits
  stage:      gate
  law:        'UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw.stdDecodingPrefetchHCapMbits
  invariants: '(antitone-in-tau2 bounded-by-static-cap lossless-0ulp)
  sealed:     ((static-cap-mbits +prefetch-static-h-cap-mbits+))
  tunable:    ()
  inputs:     ((tau2-milli : :fixnum))
  output:     :fixnum
  body:
    (fxmin static-cap-mbits (predraft-h-cap-mbits tau2-milli)))

(decoding-gate-chain prefetch-launch-admissible?
  authority:  'prefetch-coherence
  invariants: '(zero-aux-discard commit-predraft-aligned lossless-0ulp)
  inputs:     ((preempted-by-aux? : :boolean)
               (live-h-valid? : :boolean)
               (live-h-mbits : :fixnum)
               (tau2-milli : :fixnum))
  rules:
    ((preempted-by-aux? => (reject aux-preempted))
     ((not live-h-valid?) => (allow entropy-uninitialized))
     ((fx<= live-h-mbits (prefetch-h-cap-mbits tau2-milli)) => (allow entropy-within-prefetch-cap))
     (else => (reject high-entropy-suppress-prefetch))))

;; Pure Lean-bound Single-Authority In-RAM `eblk` ROI Isolation
;; (`stdDecodingRoiObserveAdmissible` in `SingleAuthorityEblkUnionCapAndHorizonSaturationLaw.lean`):
(decoding-gate-chain roi-observe-admissible?
  authority:  'single-inner-eblk
  invariants: '(single-authority zero-double-charge lossless-0ulp)
  inputs:     ((inram-strided? : :boolean)
               (verified? : :boolean)
               (force-unthrottled? : :boolean))
  rules:
    ((force-unthrottled? => (reject force-unthrottled))
     (verified? => (allow verified-wave-full-accounting))
     ((not inram-strided?) => (allow overram-cold-dma-protection))
     (else => (reject inram-unverified-eblk-inner-authority))))

;; Pure Lean-bound Shannon Entropy-Adaptive Wave-Union Cap (`adaptiveUnionCapPct` in Lean 4):
(decoding-law adaptive-union-cap-pct
  stage:      budget
  law:        'ZeroBarrierDenseWaveAndKmslSealLaw.adaptiveUnionCapPct
  invariants: '(zero-ulp-unbounded monotone-in-H monotone-in-cert lossless-0ulp)
  sealed:     ((min-pct 125)
               (max-pct 300)
               (zero-ulp-rank 2))
  tunable:    ((calm-h-mbits 1500 (1000 2000) mbits)
               (mid-h-mbits  2500 (2000 3200) mbits)
               (calm-cap-pct 125  (125  200)  pct)
               (mid-cap-pct  150  (125  225)  pct))
  inputs:     ((cert-rank : :fixnum)
               (live-h-valid? : :boolean)
               (live-h-mbits : :fixnum)
               (base-pct : :fixnum))
  output:     :fixnum
  body:
    (if (or (fx>= cert-rank zero-ulp-rank) (fx<= base-pct 0))
      0
      (let ((eff-base (clamp-fx base-pct min-pct max-pct)))
        (if (or (fx= cert-rank 1) (not live-h-valid?))
          eff-base
          (band-select-3 live-h-mbits calm-h-mbits mid-h-mbits
                         (fxmin eff-base calm-cap-pct)
                         (fxmin eff-base mid-cap-pct)
                         eff-base)))))

;; Pure Lean-bound Entropy-Stratified Asymmetric Root-Exact Mutual-Information-Preserving
;; Wave-Union Cap (`stdDecodingMiPreservingUnionCapPct` in Lean 4):
(decoding-law mi-preserving-union-cap-pct
  stage:      budget
  law:        'SingleAuthorityEblkUnionCapAndHorizonSaturationLaw.stdDecodingMiPreservingUnionCapPct
  invariants: '(zero-ulp-unbounded row0-exact monotone-in-B monotone-in-H)
  sealed:     ((max-pct 300)
               (zero-ulp-rank 2)
               (max-batch 16))
  tunable:    ((b2-floor-pct      125 (100 175) pct)
               (b4-floor-pct      175 (150 225) pct)
               (b8-calm-floor-pct 200 (175 250) pct)
               (b8-mid-floor-pct  225 (175 275) pct)
               (b8-high-floor-pct 250 (200 300) pct))
  inputs:     ((B : :fixnum)
               (cert-rank : :fixnum)
               (live-h-valid? : :boolean)
               (live-h-mbits : :fixnum)
               (base-pct : :fixnum))
  output:     :fixnum
  body:
    (if (or (fx>= cert-rank zero-ulp-rank) (fx<= base-pct 0) (fx<= B 1) (fx> B max-batch))
      0
      (if (and (fx= cert-rank 0) (fx> B 8))
        (if (and live-h-valid? (fx<= live-h-mbits 1500)) 150 175)
        (let* ((adapt   (adaptive-union-cap-pct cert-rank live-h-valid? live-h-mbits base-pct))
               (b-floor (cond
                          ((fx= B 2) b2-floor-pct)
                          ((fx<= B 4) b4-floor-pct)
                          ((and live-h-valid? (fx<= live-h-mbits 1500)) b8-calm-floor-pct)
                          ((and live-h-valid? (fx<= live-h-mbits 2500)) b8-mid-floor-pct)
                          (else b8-high-floor-pct))))
          (fxmin max-pct (fxmax adapt b-floor))))))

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

;; Pure Lean-bound Silicon-Aligned Double-Monotone In-RAM Coalesced `tau(B)` Priors
;; (`inramCoalInitTauMilli` in `AmxGqaPrewarmParityAndSiliconTauLaw.lean` Section 3):
;; aligns `B=2/4/8/16` priors to post-AMX-GQA & post-env-sync silicon ratios while preserving
;; lane/width monotonicity, shortlist dominance, `4->8` quantum fill `<= 11800 bps`, and
;; `B=16` cliff conservatism (`1.50x..1.55x`).
(def (inram-coal-init-tau-milli
       (shortlist-active? : :boolean)
       (lane : :fixnum)
       (width-bucket : :fixnum)) => :fixnum
  (if shortlist-active?
    (cond
      ((fx<= width-bucket 2)  (cond ((fx= lane 0) 1280) ((fx= lane 1) 1320) (else 1400)))
      ((fx<= width-bucket 4)  (cond ((fx= lane 0) 1800) ((fx= lane 1) 1850) (else 2050)))
      ((fx<= width-bucket 8)  (cond ((fx= lane 0) 2050) ((fx= lane 1) 2150) (else 2650)))
      (else                   (cond ((fx= lane 0) 3150) ((fx= lane 1) 3250) (else 3700))))
    (cond
      ((fx<= width-bucket 2)  (cond ((fx= lane 0) 1220) ((fx= lane 1) 1260) (else 1320)))
      ((fx<= width-bucket 4)  (cond ((fx= lane 0) 1550) ((fx= lane 1) 1650) (else 1800)))
      ((fx<= width-bucket 8)  (cond ((fx= lane 0) 1650) ((fx= lane 1) 1900) (else 2200)))
      (else                   (cond ((fx= lane 0) 2850) ((fx= lane 1) 3050) (else 3400))))))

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
    ((fx<= h-mbits 1000) (ewma-step-fx prev-mbits h-mbits 1 2))
    (else (ewma-step-fx prev-mbits h-mbits 3 4))))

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
(decoding-gate-chain aux-preempt-dflash-admissible?
  authority:  'prefetch-preserving-arbiter
  invariants: '(preserve-paid-prefetch lossless-0ulp)
  inputs:     ((aux-n : :fixnum)
               (df-cap : :fixnum)
               (df-on? : :boolean)
               (df-pf-hit? : :boolean)
               (df-not-in-cd? : :boolean)
               (aux-cand? : :boolean))
  rules:
    (((not aux-cand?) => (reject no-aux-candidate))
     ((and df-on? df-pf-hit? df-not-in-cd? (fx< aux-n df-cap)) => (reject preserve-paid-dflash-prefetch))
     (else => (allow aux-preempt-admitted))))

;; Pure Lean-bound Topological Tree Spine-Capacity Right-Censoring Law
;; (`PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.lean` Part 2):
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
(decoding-law spine-preserving-max-forks
  stage:      topology
  law:        'PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.spinePreservingMaxForks
  invariants: '(antitone-in-p01 bounded-forks lossless-0ulp)
  sealed:     ((max-forks-cap 2))
  tunable:    ((lock-in-p01-milli 850 (750 950) milli)
               (mid-p01-milli     650 (500 800) milli))
  inputs:     ((p01-milli : :fixnum)
               (allow-branch? : :boolean))
  output:     :fixnum
  body:
    (let ((hi-p (fxmax lock-in-p01-milli mid-p01-milli))
          (lo-p (fxmin lock-in-p01-milli mid-p01-milli)))
      (cond
        ((not allow-branch?) 0)
        ((fx>= p01-milli hi-p) 0)
        ((fx>= p01-milli lo-p) 1)
        (else max-forks-cap))))

;; Pure Lean-bound Probation-Preserving Adaptive In-RAM Eblk Backoff Wakeup
;; (`PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.lean` Part 3):
(decoding-law inram-eblk-wakeup-h-cap
  stage:      gate
  law:        'PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.inramEblkWakeupHCap
  invariants: '(antitone-in-backoff bounded-range lossless-0ulp)
  sealed:     ((deep-backoff-thr 6))
  tunable:    ((deep-wake-h-mbits    650 (400 900)  mbits)
               (shallow-wake-h-mbits 900 (600 1200) mbits))
  inputs:     ((backoff-cur : :fixnum))
  output:     :fixnum
  body:
    (if (fx>= backoff-cur deep-backoff-thr)
      (fxmin deep-wake-h-mbits shallow-wake-h-mbits)
      (fxmax deep-wake-h-mbits shallow-wake-h-mbits)))

(decoding-gate-chain inram-eblk-probation-wakeup?
  authority:  'single-inner-eblk
  invariants: '(single-authority probation-preserving lossless-0ulp)
  inputs:     ((pause-rem : :fixnum)
               (backoff-cur : :fixnum)
               (live-h-valid? : :boolean)
               (live-h-mbits : :fixnum))
  rules:
    (((fx<= pause-rem 0) => (reject no-active-pause))
     ((not live-h-valid?) => (reject entropy-uninitialized))
     ((fx<= live-h-mbits (inram-eblk-wakeup-h-cap backoff-cur)) => (allow calm-probation-wakeup))
     (else => (reject entropy-still-elevated))))

(def (inram-eblk-probation-wakeup-state
       (consec-blocks : :fixnum)
       (backoff-cur : :fixnum))
  (values 0 (fxmax 1 consec-blocks) (fxmax 0 backoff-cur)))

;; Pure Lean-bound Vectorized BF16 V4 Ground Max-Chunk-4 Striping Law
;; (`PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeupLaw.lean` Part 4):
(def (bf16-ground-max-chunk (v4-ready? : :boolean) (K : :fixnum)) => :fixnum
  (if (and v4-ready? (fx> K 0) (fx= (fxmodulo K 4) 0)) 4 8))

;; Coverage-exact target LM-head shortlist admission
;; (`CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw.lean` Section 1):
(decoding-gate-chain target-lmhead-shortlist-coverage-admissible?
  authority:  'coverage-exact-0ulp
  invariants: '(zero-lossy-target-truncation lossless-0ulp)
  inputs:     ((cert-rank : :fixnum)
               (hard-esc? : :boolean)
               (temp-pos? : :boolean)
               (sl-buf-valid? : :boolean)
               (certified-zero-ulp? : :boolean)
               (sl-len : :fixnum)
               (vocab-size : :fixnum))
  rules:
    (((not (or certified-zero-ulp? (>= (* sl-len 3) vocab-size))) => (reject uncertified-lossy-coverage))
     ((fx>= cert-rank 2) => (reject zero-ulp-exact-cert-active))
     (hard-esc? => (reject hard-escape-active))
     (temp-pos? => (reject stochastic-sampling-active))
     ((not sl-buf-valid?) => (reject invalid-shortlist-buffer))
     ((or (fx<= vocab-size 65536) (fx< sl-len 16384) (fx>= sl-len vocab-size)) => (reject vocab-or-shortlist-bounds))
     (else => (allow coverage-exact-shortlist-admitted))))

;; Batch-decoupled target LM-head shortlist admission
;; (`BatchShortlistDecouplingAndIncrementalFrspecTailLaw.lean`):
;; strictly rejects `B <= 1` so single-token decoding ALWAYS preserves the
;; 0-ULP exact bitplane pruner, while admitting `B >= 2` speculative verification
;; whenever coverage-exact shortlist invariants hold.
(decoding-gate-chain target-lmhead-batch-shortlist-admissible?
  authority:  'batch-decoupled-coverage-exact
  invariants: '(b1-pruner-preserved zero-lossy-target-truncation lossless-0ulp)
  inputs:     ((batch-size : :fixnum)
               (cert-rank : :fixnum)
               (hard-esc? : :boolean)
               (temp-pos? : :boolean)
               (sl-buf-valid? : :boolean)
               (certified-zero-ulp? : :boolean)
               (sl-len : :fixnum)
               (vocab-size : :fixnum))
  rules:
    (((fx<= batch-size 1) => (reject b1-exact-bitplane-pruner-dominant))
     ((not (target-lmhead-shortlist-coverage-admissible?
             cert-rank hard-esc? temp-pos? sl-buf-valid? certified-zero-ulp? sl-len vocab-size))
      => (reject coverage-exact-shortlist-rejected))
     (else => (allow batch-shortlist-admitted))))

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

;; Tile-sliced `(tn-base, grid-x)` FR-Spec packer dispatch plan
;; (`BatchShortlistDecouplingAndIncrementalFrspecTailLaw.lean`):
;; preserves immutable core rows `[0 .. k-head)` and covers `[k-head .. k-fr)`
;; in `ceil((k-fr - k-head) / 32)` tiles when `tail-only?` and 32-row aligned.
(def (frspec-pack-slice-plan (k-fr : :fixnum) (k-head : :fixnum) (tail-only? : :boolean))
  (let ((kf (fxmax 0 k-fr)))
    (if (and tail-only?
             (fx> k-head 0)
             (fx< k-head kf)
             (fx= (fxmodulo k-head 32) 0))
      (values (fxquotient k-head 32)
              (fxquotient (fx+ (fx- kf k-head) 31) 32))
      (values 0 (fxquotient (fx+ kf 31) 32)))))

;; Streaming-AST / Suffix spine-tip tail-extension admission (`Section 3`):
(decoding-gate-chain spine-tip-extension-admissible?
  authority:  'spine-tip-topology
  invariants: '(zero-gpu-draft-cost bounded-tau-ratio lossless-0ulp)
  inputs:     ((dn : :fixnum)
               (df-cap : :fixnum)
               (tip-idx : :fixnum)
               (ext-len : :fixnum)
               (match-len : :fixnum)
               (tau-base-milli : :fixnum)
               (tau-ext-milli : :fixnum)
               (in-code? : :boolean))
  rules:
    (((or (fx< dn 4) (fx>= dn df-cap) (fx< tip-idx 1) (fx>= tip-idx dn) (fx< ext-len 2))
      => (reject spine-geometry-ineligible))
     ((and (not in-code?) (fx< match-len 4))
      => (reject prose-match-too-short))
     ((or (fx< tau-base-milli 1000) (> (* tau-ext-milli 1000) (* tau-base-milli 1250)))
      => (reject verify-tau-ratio-exceeded))
     (else => (allow spine-tip-extension-admitted))))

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

;; Stream-end KV position alignment law
;; (`MultiturnQuiescentKvExcisionAndAsyncLifecycleLaw.lean` Section 1):
;; on non-recurrent graphs, rewind pipelined overshoot to `pos-before + fed-len`
;; instead of wiping the conversation KV prefix to `0`.
(def (kv-sync-aligned-pos
       (has-rec? : :boolean)
       (pos-before : :fixnum)
       (pos-after : :fixnum)
       (fed-len : :fixnum)) => :fixnum
  (let ((pb (fxmax 0 pos-before))
        (pa (fxmax 0 pos-after))
        (fl (fxmax 0 fed-len)))
    (if (fx<= pb pa)
      (let ((delta (fx- pa pb)))
        (cond
          ((fx<= delta fl) pa)
          ((not has-rec?) (fx+ pb fl))
          (else 0)))
      (if (not has-rec?) pa 0))))

;; Preemptible quiescent post-turn thought-KV excision admission law
;; (`MultiturnQuiescentKvExcisionAndAsyncLifecycleLaw.lean` Section 2):
;; strictly forbids recurrent graphs and active turns, ensuring bounded prefix
;; progress `[pos-before .. pos-before + ans-toks]` inside `max-seq - 64`.
(def (quiescent-think-excision-admissible?
       (has-rec? : :boolean)
       (think-toks : :fixnum)
       (ans-toks : :fixnum)
       (active-turns : :fixnum)
       (pos-before : :fixnum)
       (max-seq : :fixnum)
       (slot-matched? : :boolean)
       (kv-gen-matched? : :boolean)) => :boolean
  (and (not has-rec?)
       (fx> think-toks 0)
       (fx>= ans-toks 8)
       (fx= active-turns 0)
       (fx>= pos-before 0)
       (fx>= max-seq 64)
       (fx<= (fx+ pos-before ans-toks) (fx- max-seq 64))
       slot-matched?
       kv-gen-matched?))

;; Preemptible chunk progress step for quiescent thought-KV excision.
(def (quiescent-excision-next-done
       (done : :fixnum)
       (ans-toks : :fixnum)
       (chunk-cap : :fixnum)
       (active-turns : :fixnum)) => :fixnum
  (if (or (not (fx= active-turns 0)) (fx<= chunk-cap 0) (fx>= done ans-toks))
    done
    (fxmin ans-toks (fx+ done chunk-cap))))

;; O(1) reasoning parser delimiter-free fastpath admission law
;; (`MultiturnQuiescentKvExcisionAndAsyncLifecycleLaw.lean` Section 4).
(def (reasoning-parser-fastpath-admissible?
       (worker-hint-reasoning? : :boolean)
       (partial-buf-empty? : :boolean)
       (leading-label-done? : :boolean)
       (has-angle-bracket? : :boolean)) => :boolean
  (and worker-hint-reasoning?
       partial-buf-empty?
       leading-label-done?
       (not has-angle-bracket?)))

;; Turn-tail `room`-invariant hardware verify cap for diffusion horizon commits
;; (`CoalescedQ4kBn16AndTurnTailHorizonConservationLaw.lean` Section 2):
;; prevents transient turn-tail `room <= 7` from collapsing `block-size` down to 4.
(def (horizon-commit-verify-cap
       (df-vcap : :fixnum)
       (df-hw : :fixnum)) => :fixnum
  (fxmin (fxmax 0 df-vcap) (fxmax 0 df-hw)))

;; Batch-occupancy superstage fusion admission law
;; (`SuperstageFusionBatchGateLaw.lean`):
;; admits serial row-per-TG superstage fusion (`rmsnorm-merge`, `router-tri-norm`,
;; `router-dual-norm`) strictly for `1 <= B <= 4`, yielding `B >= 5` to concurrent
;; DAG multi-op parallelism so all GPU cores remain saturated.
(def (superstage-fusion-batch-admissible? (B : :fixnum)) => :boolean
  (and (fx>= B 1) (fx<= B 4)))

;; Quantum-amortized effective tau for pre-draft and prefetch entropy caps
;; (`AmortizedTauAndMoeForkGateLaw.lean` Section 1):
;; when `block-size >= 8` and `tau8-milli > 0`, amortizes the narrow `B = 2`
;; tile-quantum cliff via `min(tau2-milli, (tau8-milli * 55) / 100)`, while
;; preserving `tau2-milli` for narrow blocks (`< 8`) and failing closed to the
;; steep clamp whenever `tau8-milli >= 2728`.
(decoding-law effective-predraft-tau-milli
  stage:      gate
  law:        'AmortizedTauAndMoeForkGateLaw.effectivePredraftTauMilli
  invariants: '(monotone-in-tau2-tau8 narrow-preserves-tau2 steep-wide-fails-closed lossless-0ulp)
  sealed:     ((min-wide-block 8))
  tunable:    ((wide-amort-num 55 (45 75) pct))
  inputs:     ((tau2-milli : :fixnum)
               (tau8-milli : :fixnum)
               (block-size : :fixnum))
  output:     :fixnum
  body:
    (if (and (fx>= block-size min-wide-block) (fx> tau8-milli 0))
      (fxmin tau2-milli (fxquotient (fx* tau8-milli wide-amort-num) 100))
      tau2-milli))

;; Sparse-MoE expert-union-aware speculative tree fork probability floor (milli)
;; (`AmortizedTauAndMoeForkGateLaw.lean` Section 2):
;; preserves exact dense thresholds when `is-moe? = #f` and requires strong top-2
;; competition (`>= 260..320` milli) on sparse MoE waves to avoid paying expert-union
;; routing latency on low-probability prose forks.
(decoding-law moe-aware-fork-prob-floor-milli
  stage:      topology
  law:        'AmortizedTauAndMoeForkGateLaw.moeAwareForkFloorMilli
  invariants: '(branch-off-reject dense-identity moe-strictly-more-selective monotone-in-p0 lossless-0ulp)
  sealed:     ((reject-floor 1010)
               (hi-p0 920)
               (mid-p0 700))
  tunable:    ((moe-hi-floor  320 (240 450) milli)
               (moe-mid-floor 280 (200 400) milli)
               (moe-lo-floor  260 (180 380) milli))
  inputs:     ((p0-1-milli : :fixnum)
               (allow-branch? : :boolean)
               (is-moe? : :boolean))
  output:     :fixnum
  body:
    (cond
      ((not allow-branch?) reject-floor)
      ((not is-moe?)
       (cond ((fx>= p0-1-milli hi-p0)  160)
             ((fx>= p0-1-milli mid-p0) 120)
             (else                     100)))
      ((fx>= p0-1-milli hi-p0)  moe-hi-floor)
      ((fx>= p0-1-milli mid-p0) moe-mid-floor)
      (else                     moe-lo-floor)))

;; Sparse-MoE expert-union-aware speculative tree fork count cap
;; (`AmortizedTauAndMoeForkGateLaw.lean` Section 2):
;; preserves exact dense fork caps when `is-moe? = #f` and bounds sparse MoE
;; waves to `<= 1` fork (`0` when `p0 >= 0.92`), keeping `>= 7` spine slots at `B = 8`.
(decoding-law moe-aware-max-forks
  stage:      topology
  law:        'AmortizedTauAndMoeForkGateLaw.moeAwareMaxForks
  invariants: '(branch-off-zero dense-identity antitone-in-p0 b8-spine-ge-7 lossless-0ulp)
  sealed:     ((hi-p0 920)
               (mid-p0 700))
  tunable:    ((moe-mid-forks 1 (0 2) forks)
               (moe-lo-forks  1 (0 2) forks))
  inputs:     ((p0-1-milli : :fixnum)
               (allow-branch? : :boolean)
               (is-moe? : :boolean))
  output:     :fixnum
  body:
    (cond
      ((not allow-branch?) 0)
      ((not is-moe?)
       (cond ((fx>= p0-1-milli hi-p0)  1)
             ((fx>= p0-1-milli mid-p0) 2)
             (else                     3)))
      ((fx>= p0-1-milli hi-p0)  0)
      ((fx>= p0-1-milli mid-p0) moe-mid-forks)
      (else                     moe-lo-forks)))

;; Monotone telescoping stochastic-dominance calibrated expected length (milli-tokens)
;; (`TelescopingCalibrationAndLinearTapePrewarmLaw.lean` Section 1):
;; applies slot-1 Bernoulli calibration `cal-b2-q16` consistently across all `k >= 2`
;; and Fréchet tail calibration `cal-fr-q16` strictly to the marginal tail `(el-k - el-2)`,
;; guaranteeing `E[L(k2)] >= E[L(k1)]` for all `2 <= k1 <= k2` and failing closed when `p1 < 300`.
(decoding-law telescoping-calibrated-el-milli
  stage:      calibrate
  law:        'TelescopingCalibrationAndLinearTapePrewarmLaw.telescopingCalibratedElMilli
  invariants: '(b1-identity b2-exact-identity first-order-stochastic-dominance low-p1-fail-closed lossless-0ulp)
  sealed:     ((q16-min 65536)
               (cal-b2-max 95027)
               (cal-fr-max 88474)
               (p1-floor-milli 300))
  tunable:    ()
  inputs:     ((raw-el2-milli : :fixnum)
               (raw-el-k-milli : :fixnum)
               (p1-milli : :fixnum)
               (k : :fixnum)
               (cal-b2-q16 : :fixnum)
               (cal-fr-q16 : :fixnum))
  output:     :fixnum
  body:
    (if (fx<= k 1)
      1000
      (let* ((el2    (clamp-fx raw-el2-milli 1000 2000))
             (cap-m  (fx* k 1000))
             (el-k   (clamp-fx raw-el-k-milli el2 cap-m))
             (d1     (fx- el2 1000))
             (d-tail (fx- el-k el2))
             (c-b2   (if (fx< p1-milli p1-floor-milli) q16-min (clamp-fx cal-b2-q16 q16-min cal-b2-max)))
             (c-fr   (if (fx< p1-milli p1-floor-milli) q16-min (clamp-fx cal-fr-q16 q16-min cal-fr-max)))
             (sc     (fx+ 1000
                          (fx+ (quotient (* d1 c-b2) q16-min)
                               (quotient (* d-tail c-fr) q16-min)))))
        (fxmin cap-m sc))))

;; Zero-schizophrenia forward-causal stability cap (`ForwardCausalPipelineAndPrewarmPrefillLaw.lean` Section 1):
;; In an asynchronous pipelined decode loop where Stage 1 has already committed `n-acc` tokens
;; to GPU KV and started the next wave from `acc[n-acc - 1]`, Stage 2 MUST preserve `cap-n = n-acc`
;; (`drop = 0`) and apply governance strictly forward-causally, while synchronous execution preserves
;; exact retroactive single-token truncation (`cap-n = 1`).
(def (effective-stability-cap-n
       (allow-retroactive-trunc? : :boolean)
       (veto? : :boolean)
       (n-acc : :fixnum)) => :fixnum
  (if (and allow-retroactive-trunc? veto? (fx> n-acc 1))
    1
    n-acc))

;; Syntax-safe paragraph-loop minimum contiguous match length (`ForwardCausalPipelineAndPrewarmPrefillLaw.lean` Section 2):
;; CJK ideograph prose preserves `max(8, base-min)` (`10`), while pure non-CJK ASCII/code suffixes
;; require `max(24, 2 * base-min)` (`24`) contiguous tokens so repeated function/class headers never false-veto.
(def (paragraph-loop-effective-min-match
       (base-min : :fixnum)
       (suffix-has-cjk? : :boolean)) => :fixnum
  (let ((b (fxmax 8 base-min)))
    (if suffix-has-cjk?
      b
      (fxmax 24 (fx* 2 b)))))

;; Sustained skeleton-loop think-closure guard (`ForwardCausalPipelineAndPrewarmPrefillLaw.lean` Section 2):
;; prevents isolated numbered-list items (`Line 1:`, `Line 2:`) from force-injecting `</think>` mid-line
;; while still closing sustained consecutive skeleton loops (`next-stalls >= 3`).
(def (think-close-by-skeleton-admissible?
       (in-think? : :boolean)
       (cskel? : :boolean)
       (next-stalls : :fixnum)) => :boolean
  (and in-think? cskel? (fx>= next-stalls 3)))

;; Prewarm-aligned small-delta multi-turn prefill partition (`ForwardCausalPipelineAndPrewarmPrefillLaw.lean` Section 3):
;; partitions any In-RAM Strided small delta `1 <= n <= 31` into at most 3 chunks whose sum equals `n`
;; and whose widths all belong to the SilenceWarm prewarmed set `{1..8, 12, 16}` (`0` cold compiles).
(def (%prewarm-small-sub16 (n : :fixnum)) => :list
  (cond
    ((fx<= n 0) '())
    ((or (fx<= n 8) (fx= n 12) (fx= n 16)) (list n))
    (else (list 8 (fx- n 8)))))

(def (prewarm-aligned-small-delta-chunks
       (inram-strided? : :boolean)
       (n : :fixnum)) => :list
  (cond
    ((fx<= n 0) '())
    ((or (not inram-strided?) (fx>= n 32)) (list n))
    ((fx<= n 16) (%prewarm-small-sub16 n))
    (else (cons 16 (%prewarm-small-sub16 (fx- n 16))))))

;; Strictly dyadic In-RAM small-delta prefill partition
;; (`ZeroMissPrewarmAndDyadicPrefillLaw.lean` Section 1):
;; decomposes every small delta `1 <= n <= 31` on In-RAM Strided into descending
;; powers of two `{16, 8, 4, 2, 1}` so every chunk hits the dyadic prefill prewarm
;; closure (`pf-bws` + `ind-cache` `lm? = #f`) with zero cold recompilations.
(def (dyadic-small-delta-prefill-chunks
       (inram-strided? : :boolean)
       (n : :fixnum)) => :list
  (cond
    ((fx<= n 0) '())
    ((or (not inram-strided?) (fx>= n 32)) (list n))
    (else
     (let* ((r16 (if (fx>= n 16) (fx- n 16) n))
            (r8  (if (fx>= r16 8) (fx- r16 8) r16))
            (r4  (if (fx>= r8 4) (fx- r8 4) r8))
            (r2  (if (fx>= r4 2) (fx- r4 2) r4))
            (out (if (fx>= r2 1) '(1) '()))
            (out (if (fx>= r4 2) (cons 2 out) out))
            (out (if (fx>= r8 4) (cons 4 out) out))
            (out (if (fx>= r16 8) (cons 8 out) out)))
       (if (fx>= n 16) (cons 16 out) out)))))

;; Pure Lean-bound In-RAM indirect-cache prefill & single-token pruner body-only
;; prewarm admission predicates (`ZeroMissPrewarmAndDyadicPrefillLaw.lean` Sections 2-3).
(def (inram-ind-cache-prefill-width?
       (inram-strided? : :boolean)
       (w : :fixnum)) => :boolean
  (and inram-strided?
       (or (fx= w 1) (fx= w 2) (fx= w 4) (fx= w 8) (fx= w 16) (fx= w 32) (fx= w 64))))

(def (inram-ind-cache-b1-pruner-admissible?
       (inram-strided? : :boolean)
       (nops : :fixnum)) => :boolean
  (and inram-strided? (fx> nops 1)))

(def (shortlist-prewarm-mode-tag-required?
       (cs32-active? : :boolean)
       (pos : :fixnum)) => :boolean
  (and cs32-active? (fx>= pos 128)))

;; Pure Lean-bound In-RAM prompt prefill certificate purity law
;; (`ZeroMissPrewarmAndDyadicPrefillLaw.lean` Section 4):
;; prompt prefill (`lm? = #f` with full graph `op-end = nops`) ALWAYS enforces
;; `ZeroUlpExact` (`rank = 2`), never inheriting stale `BoundedKl` from a prior turn,
;; while pruner body-only decode (`op-end < nops`) preserves the caller's `raw-rank`.
(def (inram-prefill-effective-cert-rank
       (lm? : :boolean)
       (op-end : :fixnum)
       (nops : :fixnum)
       (raw-rank : :fixnum)) => :fixnum
  (if (and (not lm?) (fx= op-end nops))
    2
    raw-rank))

;; Pure Lean-bound double-buffered `stage-slot = 0/1` dyadic prefill closure laws
;; (`StageSlotClosureAndWideTileAmortizationLaw.lean` Section 1):
;; async dyadic small-delta prefill ping-pongs `stage-slot` `0 <-> 1` across consecutive
;; chunks, so In-RAM `ind-cache` prewarm MUST close both slots `{0, 1}` to avoid cold
;; misses on every odd-indexed chunk.
(def (inram-ind-cache-prefill-stage-slots
       (inram-strided? : :boolean)) => :list
  (if inram-strided? '(0 1) '(0)))

(def (inram-prefill-chunk-stage-slot
       (chunk-idx : :fixnum)) => :fixnum
  (bitwise-and (fxmax 0 chunk-idx) 1))

(def (inram-prefill-slot-closure-complete?
       (inram-strided? : :boolean)
       (slot0-prewarmed? : :boolean)
       (slot1-prewarmed? : :boolean)) => :boolean
  (and slot0-prewarmed? (or (not inram-strided?) slot1-prewarmed?)))
