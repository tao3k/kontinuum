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
        "types.ss"
        "rules.ss"
        "funcs.ss"
        "syntax.ss")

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
  predraft-h-cap-mbits/cfg
  predraft-h-cap-mbits/meta
  prefetch-h-cap-mbits
  prefetch-h-cap-mbits/cfg
  prefetch-h-cap-mbits/meta
  prefetch-launch-admissible?
  prefetch-launch-admissible?/explain
  prefetch-launch-admissible?/meta
  roi-observe-admissible?
  roi-observe-admissible?/explain
  roi-observe-admissible?/meta
  adaptive-union-cap-pct
  adaptive-union-cap-pct/cfg
  adaptive-union-cap-pct/meta
  mi-preserving-union-cap-pct
  mi-preserving-union-cap-pct/cfg
  mi-preserving-union-cap-pct/meta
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
  aux-preempt-dflash-admissible?/explain
  aux-preempt-dflash-admissible?/meta
  tree-spine-capacity
  spine-preserving-max-forks
  spine-preserving-max-forks/cfg
  spine-preserving-max-forks/meta
  inram-eblk-wakeup-h-cap
  inram-eblk-wakeup-h-cap/cfg
  inram-eblk-wakeup-h-cap/meta
  inram-eblk-probation-wakeup?
  inram-eblk-probation-wakeup?/explain
  inram-eblk-probation-wakeup?/meta
  inram-eblk-probation-wakeup-state
  bf16-ground-max-chunk
  target-lmhead-shortlist-coverage-admissible?
  target-lmhead-shortlist-coverage-admissible?/explain
  target-lmhead-shortlist-coverage-admissible?/meta
  frspec-adaptive-k-v2
  oov-tail-repack-admissible?
  frspec-dynamic-head-size
  spine-tip-extension-admissible?
  spine-tip-extension-admissible?/explain
  spine-tip-extension-admissible?/meta
  spine-tip-extended-nodes
  spine-tip-parent-index
  fresh-turn-calibration-reset-required?
  kv-regime-contraction-detected?
  kv-regime-b1-recal-required?
  kv-regime-tau-damp-milli
  exact-bitplane-pruner-uma-admissible?
  eagle-adaptive-tree-width
  eagle-adaptive-tree-width/cfg
  eagle-adaptive-tree-width/meta
  bpat-renewal-reward-admits?
  jacobi-adaptive-window-width
  jacobi-adaptive-window-width/cfg
  jacobi-adaptive-window-width/meta
  multi-drafter-wave-arbitrate
  multi-drafter-wave-arbitrate/explain
  multi-drafter-wave-arbitrate/meta
  ast-symbol-preempt-min-len
  ast-symbol-preempt-min-len/cfg
  ast-symbol-preempt-min-len/meta
  ast-cross-drafter-extension-budget
  ast-cross-drafter-extension-budget/cfg
  ast-cross-drafter-extension-budget/meta
  ast-cross-drafter-graft-admissible?
  ast-cross-drafter-graft-admissible?/explain
  ast-cross-drafter-graft-admissible?/meta
  multi-drafter-ast-wave-arbitrate
  multi-drafter-ast-wave-arbitrate/explain
  multi-drafter-ast-wave-arbitrate/meta
  tile-cliff-crossing-admissible?
  tile-cliff-crossing-admissible?/explain
  tile-cliff-crossing-admissible?/meta
  tile-cliff-verify-cap
  tile-cliff-verify-cap/cfg
  tile-cliff-verify-cap/meta
  ast-multihop-chain-budget
  ast-multihop-chain-budget/cfg
  ast-multihop-chain-budget/meta
  ast-indent-continuation-admissible?
  ast-indent-continuation-admissible?/explain
  ast-indent-continuation-admissible?/meta
  ast-dflash-unavailable-rescue-admissible?
  ast-dflash-unavailable-rescue-admissible?/explain
  ast-dflash-unavailable-rescue-admissible?/meta
  ast-rescue-effective-width
  aux-verify-width-cliff-cap
  aux-verify-width-cliff-cap/cfg
  aux-verify-width-cliff-cap/meta
  aux-preempt-prefetch-aware?
  aux-preempt-prefetch-aware?/explain
  aux-preempt-prefetch-aware?/meta
  dead-token-horizon-cap
  BpatGovernorRulePack.
  DflashRulePack.
  Eagle3RulePack.
  Eagle4RulePack.
  JacobiRulePack.
  StreamingAstRulePack.
  BpatGovernorDecodingProto.
  DflashDecodingProto.
  Eagle3DecodingProto.
  Eagle4DecodingProto.
  JacobiDecodingProto.
  StreamingAstDecodingProto.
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
      (let* ((adapt   (adaptive-union-cap-pct cert-rank live-h-valid? live-h-mbits base-pct))
             (b-floor (cond
                        ((fx= B 2) b2-floor-pct)
                        ((fx<= B 4) b4-floor-pct)
                        ((and live-h-valid? (fx<= live-h-mbits 1500)) b8-calm-floor-pct)
                        ((and live-h-valid? (fx<= live-h-mbits 2500)) b8-mid-floor-pct)
                        (else b8-high-floor-pct))))
        (fxmin max-pct (fxmax adapt b-floor)))))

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

;; Pure Lean-bound Bidirectional KV-Regime `B=1` Baseline Recalibration (`SMH-4b`,
;; `OverramShortlistSpineBoundedKlAndKvRegimeRecalLaw.lean`):
;; Detects >= 2x KV context shifts (both expansion `187 -> 3864` and contraction
;; `3864 -> 41`) when `max(cal-pos, cur-pos) >= 512`, preventing stale short-context
;; baselines from falsely locking out `4K+` speculation and stale `4K+` baselines from
;; over-admitting slow speculation on short turns.
(def (kv-regime-b1-recal-required?
       (cal-valid? : :boolean) (cal-pos : :fixnum) (cur-pos : :fixnum)) => :boolean
  (and cal-valid?
       (let ((hi (fxmax (fxmax 0 cal-pos) (fxmax 0 cur-pos)))
             (lo (fxmax 1 (fxmin (fxmax 0 cal-pos) (fxmax 0 cur-pos)))))
         (and (fx>= hi 512)
              (fx>= hi (fx* 2 lo))))))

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
(decoding-law eagle-adaptive-tree-width
  stage:      topology
  law:        'InramHeadroomQ4ArenaAndStdDecodingPurityLaw.eagleAdaptiveTreeWidth
  invariants: '(zero-regret-b1-collapse bounded-width lossless-0ulp)
  sealed:     ((min-spec-width 2)
               (min-width 1))
  tunable:    ((extra-margin-milli 0 (0 250) milli))
  inputs:     ((exp-tokens-b2-milli : :fixnum)
               (tau2-milli : :fixnum)
               (desired-width : :fixnum)
               (max-draft-width : :fixnum)
               (hw-cap : :fixnum))
  output:     :fixnum
  body:
    (let ((cap (fxmin max-draft-width hw-cap)))
      (cond
        ((fx<= cap min-width) min-width)
        ((fx<= exp-tokens-b2-milli (fx+ tau2-milli extra-margin-milli)) min-width)
        (else (clamp-fx desired-width min-spec-width cap)))))

;; Pure Shannon/BPAT renewal-reward admission:
(def (bpat-renewal-reward-admits?
       (exp-tokens-milli : :fixnum)
       (tau-milli : :fixnum)
       (margin-milli : :fixnum := 0)) => :boolean
  (fx> exp-tokens-milli (fx+ tau-milli (fxmax 0 margin-milli))))

;; Pure Jacobi fixed-point lookahead window sizing (0-regret bounded in `[1, cap]`):
(decoding-law jacobi-adaptive-window-width
  stage:      topology
  law:        'InramHeadroomQ4ArenaAndStdDecodingPurityLaw.jacobiAdaptiveWindowWidth
  invariants: '(zero-regret-b1-collapse bounded-width lossless-0ulp)
  sealed:     ((max-hw-window 16))
  tunable:    ((cold-window-cap 8 (4 12) tokens)
               (hot-streak-min  2 (1 4)  waves))
  inputs:     ((ngram-hit-len : :fixnum)
               (accept-streak : :fixnum)
               (hw-cap : :fixnum))
  output:     :fixnum
  body:
    (let ((cap (clamp-fx hw-cap 1 max-hw-window)))
      (cond
        ((fx<= ngram-hit-len 0) 1)
        ((fx>= accept-streak hot-streak-min) (fxmin cap (fx+ 1 ngram-hit-len)))
        (else (fxmin (fxmin cold-window-cap cap) (fx+ 1 ngram-hit-len))))))

;; Pure Declarative Multi-Drafter Wave Arbiter
;; (`StdDecodingRuleAlgebraAndDualContractLaw.lean` Section 4):
(decoding-arbitrate multi-drafter-wave-arbitrate
  invariants: '(hard-escape-dominance preserve-paid-prefetch bounded-width lossless-0ulp)
  inputs:     ((hard-esc? : :boolean)
               (df-cap : :fixnum)
               (df-on? : :boolean)
               (df-pf-hit? : :boolean)
               (df-not-cd? : :boolean)
               (df-admitted? : :boolean)
               (gram-len : :fixnum)
               (ast-len : :fixnum)
               (smin : :fixnum)
               (graft-n : :fixnum))
  rules:
    ((hard-esc?
      => (select 'none 1 hard-escape-active))
     ((and (fx>= gram-len 6)
           (aux-preempt-dflash-admissible? gram-len df-cap df-on? df-pf-hit? df-not-cd? #t))
      => (select 'soft-grammar (fxmin gram-len (fxmax 1 df-cap)) soft-grammar-preempt))
     ((and (fx>= ast-len (fxmax 6 smin))
           (aux-preempt-dflash-admissible? ast-len df-cap df-on? df-pf-hit? df-not-cd? #t))
      => (select 'streaming-ast (fxmin ast-len (fxmax 1 df-cap)) streaming-ast-preempt))
     ((and df-on? df-admitted?)
      => (select 'dflash (fxmin (fxmax 1 df-cap) (fxmax 1 graft-n)) dflash-primary-with-graft))
     ((fx> gram-len 1)
      => (select 'soft-grammar (fxmin gram-len (fxmax 1 df-cap)) soft-grammar-fallback))
     ((fx> ast-len 1)
      => (select 'streaming-ast (fxmin ast-len (fxmax 1 df-cap)) streaming-ast-fallback))
     (else
      => (select 'none 1 fallback-direct-b1))))

;; Pure Declarative Cross-Drafter Structured Streaming AST / Symbol-Tree Acceleration Laws
;; (`Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.lean` Sections 3-4):
(decoding-law ast-symbol-preempt-min-len
  stage:      arbitrate
  law:        'Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.astSymbolPreemptMinLen
  invariants: '(prose-safe antitone-in-ast-evidence bounded-range lossless-0ulp)
  sealed:     ((abs-min-len 3)
               (abs-max-len 12))
  tunable:    ((ast-base-min-len 6 (4 10) tokens)
               (ast-symbol-bonus 2 (0 3)  tokens)
               (ast-delim-bonus  1 (0 2)  tokens))
  inputs:     ((in-code? : :boolean)
               (symbol-exact? : :boolean)
               (delim-depth : :fixnum)
               (smin : :fixnum))
  output:     :fixnum
  body:
    (let* ((hi-floor   (fxmax ast-base-min-len smin))
           (hi-clamped (clamp-fx hi-floor abs-min-len abs-max-len)))
      (if (not in-code?)
        hi-clamped
        (let ((raw (fx- (fx- hi-floor (if symbol-exact? ast-symbol-bonus 0))
                        (if (fx>= delim-depth 1) ast-delim-bonus 0))))
          (clamp-fx raw abs-min-len hi-clamped)))))

(decoding-law ast-cross-drafter-extension-budget
  stage:      topology
  law:        'Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.astCrossDrafterExtensionBudget
  invariants: '(capacity-safe bounded-extension monotone-in-code lossless-0ulp)
  sealed:     ((max-ast-ext 12))
  tunable:    ((ast-prose-ext-cap 4 (2 8)  tokens)
               (ast-code-ext-cap  8 (4 12) tokens))
  inputs:     ((dn : :fixnum)
               (df-cap : :fixnum)
               (in-code? : :boolean)
               (symbol-exact? : :boolean)
               (delim-depth : :fixnum))
  output:     :fixnum
  body:
    (if (or (fx< dn 2) (fx>= dn df-cap))
      0
      (let* ((spare (fx- df-cap dn))
             (cap   (if in-code?
                      (fxmin max-ast-ext
                             (fx+ ast-code-ext-cap
                                  (if (and symbol-exact? (fx>= delim-depth 1)) 2 0)))
                      (fxmin max-ast-ext ast-prose-ext-cap))))
        (fxmin spare cap))))

(decoding-gate-chain ast-cross-drafter-graft-admissible?
  authority:  'ast-symbol-topology
  invariants: '(zero-gpu-draft-cost symbol-exact-moe-admit lossless-0ulp)
  inputs:     ((in-code? : :boolean)
               (cand-len : :fixnum)
               (match-depth : :fixnum)
               (df-cap : :fixnum)
               (has-moe? : :boolean)
               (symbol-exact? : :boolean))
  rules:
    (((fx< df-cap 2) => (reject verify-cap-too-small))
     ((fx< cand-len 2) => (reject ast-chain-too-short))
     ((and (not in-code?) (not symbol-exact?)) => (reject prose-without-exact-symbol))
     ((and has-moe? (not symbol-exact?) (fx< match-depth 4)) => (reject moe-shallow-ast-match))
     (else => (allow ast-cross-drafter-graft-admitted))))

(decoding-arbitrate multi-drafter-ast-wave-arbitrate
  invariants: '(hard-escape-dominance preserve-paid-prefetch ast-aware-preemption bounded-width lossless-0ulp)
  inputs:     ((hard-esc? : :boolean)
               (df-cap : :fixnum)
               (df-on? : :boolean)
               (df-pf-hit? : :boolean)
               (df-not-cd? : :boolean)
               (df-admitted? : :boolean)
               (gram-len : :fixnum)
               (ast-len : :fixnum)
               (ast-min-len : :fixnum)
               (graft-n : :fixnum))
  rules:
    ((hard-esc?
      => (select 'none 1 hard-escape-active))
     ((and (fx>= gram-len 6)
           (aux-preempt-dflash-admissible? gram-len df-cap df-on? df-pf-hit? df-not-cd? #t))
      => (select 'soft-grammar (fxmin gram-len (fxmax 1 df-cap)) soft-grammar-preempt))
     ((and (fx>= ast-len (clamp-fx ast-min-len 3 12))
           (aux-preempt-dflash-admissible? ast-len df-cap df-on? df-pf-hit? df-not-cd? #t))
      => (select 'streaming-ast (fxmin ast-len (fxmax 1 df-cap)) streaming-ast-preempt))
     ((and df-on? df-admitted?)
      => (select 'dflash (fxmin (fxmax 1 df-cap) (fxmax 1 graft-n)) dflash-primary-with-graft))
     ((fx> gram-len 1)
      => (select 'soft-grammar (fxmin gram-len (fxmax 1 df-cap)) soft-grammar-fallback))
     ((fx> ast-len 1)
      => (select 'streaming-ast (fxmin ast-len (fxmax 1 df-cap)) streaming-ast-fallback))
     (else
      => (select 'none 1 fallback-direct-b1))))

;; Pure Lean-bound Shannon Hardware-Tile-Cliff Crossing Admission Law
;; (`Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.lean` Section 2):
;; within the hardware tile quantum (`cand-w <= tile-m`), always admissible;
;; across the cliff (`cand-w > tile-m`), strictly requires throughput dominance:
;; `(base-el-milli + ext-gain-milli) * tau-tile-us > base-el-milli * tau-over-us`.
(decoding-gate-chain tile-cliff-crossing-admissible?
  authority:  'tile-cliff-arbiter
  invariants: '(tile-cliff-throughput-dominance lossless-0ulp)
  inputs:     ((tile-m : :fixnum)
               (cand-w : :fixnum)
               (base-el-milli : :fixnum)
               (ext-gain-milli : :fixnum)
               (tau-tile-us : :fixnum)
               (tau-over-us : :fixnum))
  rules:
    (((fx<= cand-w tile-m) => (allow within-hardware-tile-quantum))
     ((or (fx<= tau-tile-us 0) (fx<= tau-over-us 0)
          (fx<= base-el-milli 0) (fx<= ext-gain-milli 0))
      => (reject missing-tile-cliff-telemetry))
     ((> (* (+ base-el-milli ext-gain-milli) tau-tile-us)
         (* base-el-milli tau-over-us))
      => (allow tile-cliff-throughput-dominant))
     (else => (reject tile-cliff-throughput-regression))))

;; Pure Lean-bound Hardware-Tile-Cliff Verify-Cap Law
;; (`Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.lean` Section 2):
;; clamps `raw-cap` to `hw-tile-m` whenever crossing `hw-tile-m` fails strict
;; Shannon throughput dominance (`<= raw-cap`, `>= 1` whenever `raw-cap >= 1`).
(decoding-law tile-cliff-verify-cap
  stage:      topology
  law:        'Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.tileCliffVerifyCap
  invariants: '(bounded-by-raw-cap positive-cap tile-cliff-throughput-dominance lossless-0ulp)
  sealed:     ((min-tile-quantum 2))
  tunable:    ((hw-tile-m 8 (4 16) tokens))
  inputs:     ((raw-cap : :fixnum)
               (base-el-milli : :fixnum)
               (ext-gain-milli : :fixnum)
               (tau-tile-us : :fixnum)
               (tau-over-us : :fixnum))
  output:     :fixnum
  body:
    (let ((rc (fxmax 1 raw-cap))
          (tm (fxmax min-tile-quantum hw-tile-m)))
      (if (fx<= rc tm)
        rc
        (if (tile-cliff-crossing-admissible? tm rc base-el-milli ext-gain-milli tau-tile-us tau-over-us)
          rc
          tm))))

;; Pure Lean-bound Multi-Hop Streaming AST Chain Budget Law
;; (`Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.lean` Section 3):
;; strictly `0` in prose or when `< 2` slots remain, else bounded by both `avail-slots` and `max-chain`.
(decoding-law ast-multihop-chain-budget
  stage:      budget
  law:        'Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.astMultihopChainBudget
  invariants: '(prose-zero-budget bounded-by-avail-and-max lossless-0ulp)
  sealed:     ((min-multihop-len 2))
  tunable:    ((ast-multihop-cap 6 (2 12) tokens))
  inputs:     ((max-chain : :fixnum)
               (avail-slots : :fixnum)
               (in-code? : :boolean))
  output:     :fixnum
  body:
    (if (or (not in-code?) (fx< avail-slots min-multihop-len) (fx< max-chain min-multihop-len))
      0
      (fxmin avail-slots (fxmin max-chain (fxmax min-multihop-len ast-multihop-cap)))))

;; Pure Lean-bound Block-Indentation Continuation Gate
;; (`Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.lean` Section 3):
;; strictly prose-safe AND string-literal-safe.
(decoding-gate-chain ast-indent-continuation-admissible?
  authority:  'streaming-ast-indent
  invariants: '(prose-safe string-literal-safe lossless-0ulp)
  inputs:     ((in-code? : :boolean)
               (after-nl? : :boolean)
               (last-line-colon? : :boolean)
               (indent-tok-valid? : :boolean)
               (in-string? : :boolean))
  rules:
    (((not in-code?) => (reject indent-outside-code))
     (in-string? => (reject indent-inside-string-literal))
     ((not after-nl?) => (reject indent-not-after-newline))
     ((not last-line-colon?) => (reject indent-no-block-colon))
     ((not indent-tok-valid?) => (reject indent-token-unobserved))
     (else => (allow indent-continuation-admitted))))

;; Pure Lean-bound DFlash-Unavailable (`cooldown` / `eblk`) Zero-GPU Streaming-AST Rescue Law
;; (`Pillar7Bk128DualWeightTilePhysicsAndAstRescueLaw.lean` Section 3):
;; never interferes when DFlash is available, strictly prose-safe without exact symbol evidence,
;; and strictly bounds rescued verify width to `[1, df-cap]`.
(decoding-gate-chain ast-dflash-unavailable-rescue-admissible?
  authority:  'streaming-ast-rescue
  invariants: '(dflash-non-interference prose-safe bounded-width lossless-0ulp)
  inputs:     ((dflash-avail? : :boolean)
               (in-code? : :boolean)
               (symbol-exact? : :boolean)
               (ast-len : :fixnum)
               (df-cap : :fixnum))
  rules:
    ((dflash-avail? => (reject dflash-active-no-rescue))
     ((fx< df-cap 2) => (reject verify-cap-too-small))
     ((fx< ast-len 2) => (reject ast-chain-too-short))
     ((and (not in-code?) (not symbol-exact?)) => (reject prose-without-exact-symbol))
     (else => (allow ast-rescue-admitted))))

(def (ast-rescue-effective-width
       (dflash-avail? : :boolean) (in-code? : :boolean) (symbol-exact? : :boolean)
       (ast-len : :fixnum) (df-cap : :fixnum)) => :fixnum
  (if (ast-dflash-unavailable-rescue-admissible? dflash-avail? in-code? symbol-exact? ast-len df-cap)
    (fxmin ast-len df-cap)
    1))

;; Pure Lean-bound Universal Auxiliary Drafter M-Tile Cliff Verify-Cap Law
;; (`Pillar8PlainChatOoppAuxCliffAndHorizonLaw.lean` Section 2):
;; prevents speculative auxiliary drafters (`ec`, `suffix`, `trace-jit`) from crossing
;; the `M_tile = 8` hardware cliff (`B=16`, `+80..+100%` latency) unless conservative
;; expected gain strictly dominates `tau16 / tau8`.
(decoding-law aux-verify-width-cliff-cap
  stage:      topology
  law:        'Pillar8PlainChatOoppAuxCliffAndHorizonLaw.auxVerifyWidthCliffCap
  invariants: '(bounded-by-inputs m-tile-cliff-dominance lossless-0ulp)
  sealed:     ((min-tile-quantum 2))
  tunable:    ((aux-cliff-tile-m 8 (4 16) tokens))
  inputs:     ((aux-n : :fixnum)
               (raw-cap : :fixnum)
               (r-bps : :fixnum)
               (tau8-milli : :fixnum)
               (tau16-milli : :fixnum))
  output:     :fixnum
  body:
    (let* ((eff-n (fxmin (fxmax 1 aux-n) (fxmax 1 raw-cap)))
           (tm    (fxmax min-tile-quantum aux-cliff-tile-m)))
      (cond
        ((fx<= eff-n tm) eff-n)
        ((fx<= tau16-milli tau8-milli) eff-n)
        ((or (fx<= tau8-milli 0) (fx<= r-bps 0)) tm)
        (else
         (let* ((base-w     (* tm 10000))
                (extra-gain (* (fx- eff-n tm) r-bps)))
           (if (> (* (+ base-w extra-gain) tau8-milli)
                  (* base-w tau16-milli))
             eff-n
             tm))))))

;; Pure Lean-bound Prefetch-Preserving Auxiliary Preemption Gate
;; (`Pillar8PlainChatOoppAuxCliffAndHorizonLaw.lean` Section 2):
;; never discards an already-paid ready DFlash GPU prefetch (`df-pf-hit? = #t`)
;; unless an exact `trace-jit` match dominates (`tj-pre? = #t`) or DFlash is inactive.
(decoding-gate-chain aux-preempt-prefetch-aware?
  authority:  'prefetch-preserving-aux-arbiter
  invariants: '(zero-wasted-ready-prefetch-discards lossless-0ulp)
  inputs:     ((aux-n : :fixnum)
               (min-len : :fixnum)
               (df-on? : :boolean)
               (df-ready? : :boolean)
               (df-pf-hit? : :boolean)
               (tj-pre? : :boolean)
               (base-eligible? : :boolean))
  rules:
    (((or (not base-eligible?) (fx<= aux-n 1)) => (reject aux-ineligible-or-trivial))
     ((or (not df-on?) (not df-ready?)) => (allow dflash-inactive-aux-fallback))
     ((and df-pf-hit? (not tj-pre?)) => (reject preserve-ready-dflash-prefetch))
     ((and df-pf-hit? tj-pre? (fx< aux-n min-len)) => (reject tj-too-short-for-prefetch-discard))
     ((or tj-pre? (fx>= aux-n min-len)) => (allow aux-preempt-admitted))
     (else => (reject aux-below-min-len))))

;; Pure Lean-bound Dead-Token Horizon Conservation Law
;; (`Pillar8PlainChatOoppAuxCliffAndHorizonLaw.lean` Section 3):
;; rounds `min(cfg-blk, max-verify-cap)` down to the canonical diffusion block bucket
;; `{4, 8, 16}` so DFlash never diffuses provably unverifiable dead tokens (`j >= max-verify-cap`).
(def (dead-token-horizon-cap (cfg-blk : :fixnum) (max-verify-cap : :fixnum := 0)) => :fixnum
  (let ((raw (if (fx> max-verify-cap 0) (fxmin cfg-blk max-verify-cap) cfg-blk)))
    (cond ((fx>= raw 16) 16)
          ((fx>= raw 8)   8)
          (else           4))))

;; Canonical Feature Rule Packs (0 sealed leakage; unified schema & audit ledger).
(decoding-rule-pack BpatGovernorRulePack.
  pack-id:  'bpat-governor
  laws:     (adaptive-union-cap-pct/meta mi-preserving-union-cap-pct/meta inram-eblk-wakeup-h-cap/meta)
  gates:    (roi-observe-admissible?/meta inram-eblk-probation-wakeup?/meta
             aux-preempt-dflash-admissible?/meta target-lmhead-shortlist-coverage-admissible?/meta)
  arbiters: (multi-drafter-wave-arbitrate/meta multi-drafter-ast-wave-arbitrate/meta))

(decoding-rule-pack DflashRulePack.
  pack-id:  'dflash
  laws:     (predraft-h-cap-mbits/meta prefetch-h-cap-mbits/meta spine-preserving-max-forks/meta
             tile-cliff-verify-cap/meta aux-verify-width-cliff-cap/meta)
  gates:    (prefetch-launch-admissible?/meta roi-observe-admissible?/meta
             inram-eblk-probation-wakeup?/meta spine-tip-extension-admissible?/meta
             tile-cliff-crossing-admissible?/meta aux-preempt-prefetch-aware?/meta)
  arbiters: (multi-drafter-wave-arbitrate/meta multi-drafter-ast-wave-arbitrate/meta))

(decoding-rule-pack Eagle3RulePack.
  pack-id:  'eagle3
  laws:     (eagle-adaptive-tree-width/meta)
  gates:    (roi-observe-admissible?/meta)
  arbiters: ())

(decoding-rule-pack Eagle4RulePack.
  pack-id:  'eagle4
  laws:     (eagle-adaptive-tree-width/meta spine-preserving-max-forks/meta)
  gates:    (roi-observe-admissible?/meta spine-tip-extension-admissible?/meta)
  arbiters: (multi-drafter-wave-arbitrate/meta multi-drafter-ast-wave-arbitrate/meta))

(decoding-rule-pack JacobiRulePack.
  pack-id:  'jacobi
  laws:     (jacobi-adaptive-window-width/meta)
  gates:    (roi-observe-admissible?/meta)
  arbiters: ())

(decoding-rule-pack StreamingAstRulePack.
  pack-id:  'streaming-ast
  laws:     (ast-symbol-preempt-min-len/meta ast-cross-drafter-extension-budget/meta
             ast-multihop-chain-budget/meta)
  gates:    (ast-cross-drafter-graft-admissible?/meta spine-tip-extension-admissible?/meta
             aux-preempt-dflash-admissible?/meta ast-indent-continuation-admissible?/meta
             ast-dflash-unavailable-rescue-admissible?/meta)
  arbiters: (multi-drafter-ast-wave-arbitrate/meta))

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
  pruner-uma-ok?:    exact-bitplane-pruner-uma-admissible?
  rule-pack:         BpatGovernorRulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema BpatGovernorRulePack.))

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
  pruner-uma-ok?:    exact-bitplane-pruner-uma-admissible?
  tile-cliff-ok?:    tile-cliff-crossing-admissible?
  tile-cliff-cap:    tile-cliff-verify-cap
  aux-cliff-cap:     aux-verify-width-cliff-cap
  aux-preempt-pf?:   aux-preempt-prefetch-aware?
  dead-horizon-cap:  dead-token-horizon-cap
  rule-pack:         DflashRulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema DflashRulePack.))

(.def (Eagle3DecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'eagle3
  paper-family:      'feature-tree-drafter
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  tap-layer-count:   3
  select-width:      eagle-adaptive-tree-width
  rule-pack:         Eagle3RulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema Eagle3RulePack.))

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
  select-width:      eagle-adaptive-tree-width
  rule-pack:         Eagle4RulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema Eagle4RulePack.))

(.def (JacobiDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'jacobi
  paper-family:      'fixed-point-jacobi
  owner-plane:       'std
  verification-mode: 'fixed-point-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  select-width:      jacobi-adaptive-window-width
  rule-pack:         JacobiRulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema JacobiRulePack.))

(.def (StreamingAstDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'streaming-ast
  paper-family:      'streaming-ast-symbol-tree
  owner-plane:       'std
  verification-mode: 'ast-graft-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  preempt-min-len:   ast-symbol-preempt-min-len
  extension-budget:  ast-cross-drafter-extension-budget
  multihop-budget:   ast-multihop-chain-budget
  graft-admissible?: ast-cross-drafter-graft-admissible?
  indent-admissible?: ast-indent-continuation-admissible?
  rescue-admissible?: ast-dflash-unavailable-rescue-admissible?
  rescue-width:       ast-rescue-effective-width
  arbitrate-wave:    multi-drafter-ast-wave-arbitrate
  rule-pack:         StreamingAstRulePack.
  tunable-schema:    (decoding-rule-pack-tunable-schema StreamingAstRulePack.))

(def (canonical-std-decoding-specs)
  (list DflashDecodingProto.
        Eagle3DecodingProto.
        Eagle4DecodingProto.
        JacobiDecodingProto.
        BpatGovernorDecodingProto.
        StreamingAstDecodingProto.))

(for-each validate-decoding-algorithm! (canonical-std-decoding-specs))
