;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Lean-Bound DFlash Governance, Tau-Regime, FR-Spec Tail-Pinning,
;;; 1-CB Fused Ground+Diffusion Admissibility, & Tap-Hamming Coherence Policy
;;; (`runtime/epistemic-collapse/dflash-governance-policy.ss`).
;;;
;;; Strictly ZERO GPU tape submission, ZERO I/O, ZERO C/FFI.

(import (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-cert-kind pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-coal-ready?)
        (only-in "dflash-config-and-taps.ss" dflash-ground-rebase-needed?)
        "speculative-roi-gate.ss"
        (only-in "features/jacobi-lookahead/shannon-bpat-optimality-policy.ss"
                 shannon-bpat-dflash-cal-scale-milli
                 shannon-bpat-marginal-cold-expert-admissible?))

(export
  dflash-effective-cal-scale
  dflash-fifo-pipeline-safe?
  dflash-async-ground-write-safe?
  dflash-pure-verify-wave-ms
  dflash-topk-splitk-count
  dflash-tree-node-cold-byte-admissible?
  dflash-warm-splitk-ctx
  dflash-warm-calibration-clean-ms
  dflash-clean-obs-update-admissible?
  dflash-clean-obs-next-ewma
  dflash-init-tau-b2
  dflash-init-tau-b4
  dflash-init-tau-b8
  dflash-init-tau-b16
  dflash-effective-cert-rank
  dflash-asymmetric-tau-lane
  dflash-unified-asymmetric-tau-lane
  dflash-effective-inram-zero-ulp-tau
  dflash-prefetch-reuse-admissible?
  dflash-commit-should-stash-b1?
  dflash-fused-ground-diffusion-admissible?
  dflash-tap-hamming-in-flight-action
  dflash-tap-hamming-sample-admissible?
  dflash-init-tau-for-cert
  dflash-init-tau-for-regime
  %dflash-inram-strided?
  %dflash-coal-ready?
  dflash-frspec-head-size
  dflash-adaptive-frspec-k
  dflash-effective-block-size
  dflash-initial-active-block-size
  dflash-horizon-realized-demand
  dflash-adaptive-diffusion-block-size
  dflash-robust-tau-obs-ratio
  lmhead-shortlist-cert-admissible?
  dflash-shortlist-prewarm-admissible?
  %build-frspec-core-set
  dflash-plan-frspec-tail-pin!
  dflash-attn-regime-bucket
  dflash-tape-patch-safe?
  dflash-tap-scatter-b-imm-offset
  dflash-renewal-reward-ms-per-tok
  dflash-hw-tau-bucket
  dflash-stepped-tau-for-width
  dflash-inram-unprefetched-predraft-admissible?
  dflash-fused-prefetch-entropy-admissible?
  dflash-shannon-predraft-h-cap-mbits
  dflash-prefetch-h-cap-mbits
  dflash-prefetch-launch-admissible?
  dflash-roi-observe-admissible?
  dflash-horizon-saturated?
  dflash-next-horizon-sat-streak
  dflash-b1-t1-calibration-mode
  dflash-inram-eblk-next-state
  dflash-inram-eblk-backoff-next
  dflash-inram-eblk-pause-wakeup?
  dflash-bf16-ground-width-bucket
  dflash-bf16-ground-rows-per-tg
  dflash-bf16-v4-admissible?
  dflash-symmetric-roi-base-b1-ms
  dflash-async-stash-cap-flush-admissible?
  dflash-aux-preempt-admissible?
  dflash-tree-spine-capacity
  dflash-spine-preserving-max-forks
  dflash-inram-eblk-wakeup-h-cap
  dflash-inram-eblk-probation-wakeup?
  dflash-inram-eblk-probation-wakeup-state
  dflash-bf16-ground-max-chunk
  dflash-effective-post-chunk-window
  dflash-frspec-async-plan-admissible?
  focal-facts-async-defer-admissible?
  dflash-moe-pure-b1-admissible?
  dflash-b1-pre-drain-required?
  dflash-chunk-stale-rollback-required?
  dflash-prefill-sync-rollback-required?
  dflash-turn-horizon-preserved-block-size
  dflash-warm-prime-block-sizes
  dflash-splitk-linear-splits
  dflash-dual-qknorm-admissible?)

;; Pure Lean-bound single-calibration non-compounding selector
;; (`shannon_prefill_deadline_warm_prime_and_single_cal_sound`):
;; once `total-blocks >= 4`, live `diff-cal-q16` directly calibrates `el-raw`
;; against observed `n-acc / el-raw`; returning `1.0` prevents double-discounting
;; `cal-scale * diff-cal-q16` that causes false entropy blocks and canary sleeps.
(def (dflash-effective-cal-scale (emp-p-milli : :fixnum) (total-blocks : :fixnum)) => :flonum
  (if (fx>= total-blocks 4)
    1.0
    (fl/ (:- (exact->inexact (shannon-bpat-dflash-cal-scale-milli emp-p-milli)) :flonum) 1000.0)))

;; Pure Lean-bound serial FIFO GPU queue stash-flush pipelining predicate
;; (`shannon_adaptive_gg_superwave_and_fifo_pipeline_sound`):
;; pipelining stash-flush asynchronously right before a waited barrier CB on the
;; exact same FIFO command queue cuts host waits `2 -> 1` while preserving causal order.
(def (dflash-fifo-pipeline-safe?
       (same-fifo-queue? : :boolean) (flush-seq : :fixnum)
       (bar-seq : :fixnum) (stash-n : :fixnum) (host-waits : :fixnum)) => :boolean
  (and same-fifo-queue?
       (fx> stash-n 0)
       (fx< flush-seq bar-seq)
       (fx= host-waits 1)))

;; Pure Lean-bound async DFlash context-grounding `acc-idx` hazard-freedom guard
;; (`shannon_q40_coalesced_ind_and_async_dflash_ground_sound`):
;; forbids overwriting `acc-idx` on the host while an unwaited async ground ticket is live
;; unless the ticket is drained first.
(def (dflash-async-ground-write-safe?
       (pending-tk-valid? : :boolean)
       (needs-acc-idx-write? : :boolean)
       (drained-before-write? : :boolean)) => :boolean
  (or (not needs-acc-idx-write?)
      (not pending-tk-valid?)
      drained-before-write?))

;; Pure Lean-bound isolated target-verify wave timing (`dflash_pure_verify_tau_and_coordinator_mirror_sound`):
;; sampled strictly `[t-ver0-us .. t-ver1-us]` around `jacobi-device-exec-wave!` so `tau(B)`
;; is provably invariant to DFlash draft and stash-flush GPU sync durations.
(def (dflash-pure-verify-wave-ms (t-ver0-us : :flonum) (t-ver1-us : :flonum)) => :flonum
  (flmax 1.0 (fl/ (flmax 0.0 (fl- t-ver1-us t-ver0-us)) 1000.0)))

;; Pure Lean-bound adaptive Split-K chunk count (`dflash_splitk_partitioned_entropy_merge_exact_sound`):
;; `S = clamp(cdiv(K_fr, 2048), 1, 32)` (ZERO hardcoded GPU core count; <= 8 regs/thread for K_fr <= 65536).
(def (dflash-topk-splitk-count (k-fr : :fixnum)) => :fixnum
  (fxmax 1 (fxmin 32 (fxquotient (fx+ (fxmax 1 k-fr) 2047) 2048))))

;; Pure Lean-bound DFlash cold-byte tree filter (`delimited_control_http_purity_adaptive_headroom_and_dflash_cold_filter_sound`):
;; In-RAM Strided (`inram-strided? = #t`) executes with ZERO pruning overhead;
;; Over-RAM / Elastic-VMM (`inram-strided? = #f`) delegates to `shannon-bpat-marginal-cold-expert-admissible?`,
;; preserving depth-0 `0-ULP` anchors while pruning low-probability cold-DMA forks pre-verify!
(def (dflash-tree-node-cold-byte-admissible?
       (inram-strided? : :boolean)
       (depth : :fixnum)
       (is-fork? : :boolean)
       (prob : :flonum)
       (base-bytes : :fixnum := 2000)
       (delta-compute-bytes : :fixnum := 200)
       (d-cold-spine : :fixnum := 1)
       (d-cold-fork : :fixnum := 3)
       (exp-bytes : :fixnum := 2)
       (rho-tier-bps : :fixnum := 500000)
       (min-gain-bps : :fixnum := 10300)) => :boolean
  (if inram-strided?
    #t
    (let ((pi-bps (fxmax 0 (fxmin 10000 (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 prob)) 10000.0))))))
          (d-cold (if is-fork? d-cold-fork d-cold-spine)))
      (shannon-bpat-marginal-cold-expert-admissible?
        depth pi-bps base-bytes delta-compute-bytes d-cold exp-bytes rho-tier-bps min-gain-bps))))

;; Pure Lean-bound Split-K DFlash warm-prime context length (`inram_prewarm_closure_sound`):
;; primes `p-bidir-sw-amx-sk` + `p-bidir-sw-sk-red` (`ctx >= 64`) during load/warm
;; instead of triggering a 106ms Metal PSO compile spike on live Wave 0!
(def (dflash-warm-splitk-ctx (real-mtap? : :boolean) (max-ctx : :fixnum) (block-size : :fixnum)) => :fixnum
  (if (and real-mtap? (fx>= max-ctx (fx+ 128 block-size))) 128 0))

;; Pure Lean-bound 3-pass steady-state Maxwell's Demon observer calibration
;; (`dflashWarmCalibrationCleanMs`): discards pass 1 (post-compile clock-ramp / cold-paging
;; transient) and takes the steady-state minimum of passes 2 and 3, eliminating single-shot
;; cold-load lock-in of `clean-diff-ms-ewma`.
(def (dflash-warm-calibration-clean-ms
       (pass1-ms : :flonum) (pass2-ms : :flonum) (pass3-ms : :flonum)) => :flonum
  (cond
    ((and (fl> pass2-ms 0.01) (fl> pass3-ms 0.01))
     (flmax 0.01 (flmin pass2-ms pass3-ms)))
    ((fl> pass3-ms 0.01) (flmax 0.01 pass3-ms))
    ((fl> pass2-ms 0.01) (flmax 0.01 pass2-ms))
    ((fl> pass1-ms 0.01) (flmax 0.01 pass1-ms))
    (else 0.0)))

;; Pure Lean-bound guard (`dflash_cold_compile_never_poisons_clean_obs`):
;; steady-state `clean-diff-ms-ewma` may ONLY be updated on warm tape-cache hits
;; with zero queued async context-grounding CBs, eliminating cold PSO compile poisoning.
(def (dflash-clean-obs-update-admissible? (tape-hit? : :boolean) (had-pend? : :boolean)) => :boolean
  (and tape-hit? (not had-pend?)))

;; Pure Lean-bound asymmetric steady-state clean-observer EWMA (`dflashCleanObsNextEwma`):
;;   - Strictly forbids updates on fused-prefetch hits (`reuse? = #t`, where host CPU overlap
;;     can mask true GPU diffusion latency), cold tape misses (`not tape-hit?`), pipelined
;;     grounding (`had-pend? = #t`), or `> 2.5x` thermal/OS jitter spikes.
;;   - Adapts `2x` faster downward (`0.50/0.50`) when a provably clean unpipelined GPU hit
;;     finishes faster than a stale inflated estimate, while smoothing upward at `0.75/0.25`.
(def (dflash-clean-obs-next-ewma
       (prev-ms : :flonum)
       (waited-ms : :flonum)
       (tape-hit? : :boolean)
       (had-pend? : :boolean)
       (reuse? : :boolean)) => :flonum
  (let ((w (flmax 0.01 waited-ms)))
    (if (or reuse? (not (dflash-clean-obs-update-admissible? tape-hit? had-pend?)))
      prev-ms
      (cond
        ((fl<= prev-ms 0.01) w)
        ((fl> w (fl* 2.5 prev-ms)) prev-ms)
        ((fl< w prev-ms) (fl+ (fl* 0.50 prev-ms) (fl* 0.50 w)))
        (else (fl+ (fl* 0.75 prev-ms) (fl* 0.25 w)))))))

;; Pure Lean-bound In-RAM Strided vs Over-RAM `DFlash` initial `tau(B)` priors & cert-rank invariance
;; (`dflash_inram_cert_invariant_tau_and_reset_persistence_sound`):
;; On In-RAM Strided (`stage_copies == 0`), all certificate ranks execute identical exact GPU kernels,
;; so `tau(B)` collapses onto shared lane `0` (breaking the `rk=2` `2.55/3.45` exploration deadlock!);
;; on Over-RAM staging (`inram-strided? = #f`), strict cert-rank isolation (`0/1/2`) is preserved.
(def (dflash-init-tau-b2 (inram-strided? : :boolean)) => :flonum (if inram-strided? 1.25 1.55))
(def (dflash-init-tau-b4 (inram-strided? : :boolean)) => :flonum (if inram-strided? 1.70 2.05))
(def (dflash-init-tau-b8 (inram-strided? : :boolean)) => :flonum (if inram-strided? 2.40 2.70))
(def (dflash-init-tau-b16 (inram-strided? : :boolean)) => :flonum (if inram-strided? 2.90 3.55))

(def (dflash-effective-cert-rank (inram-strided? : :boolean) (cert-rank : :fixnum)) => :fixnum
  (if inram-strided?
    0
    (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2))))

;; Pure Lean-bound Regime-Stratified Asymmetric Tau Lane (`AsymmetricRegimeDecouplingSafety.lean`):
;; Keeps `BoundedKl (0)`, `ArgmaxInvariant (1)`, and `ZeroUlpExact (2)` strictly isolated
;; whenever In-RAM Asymmetric Wave-Union (`inram-strided? && coal-ready?`) OR Over-RAM is active,
;; preventing occasional `ZeroUlpExact` snaps from poisoning `BoundedKl` Wave-Union `tau(B)`.
(def (dflash-asymmetric-tau-lane (inram-strided? : :boolean)
                                 (coal-ready? : :boolean)
                                 (cert-rank : :fixnum)) => :fixnum
  (if (and inram-strided? (not coal-ready?))
    0
    (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2))))

;; Pure Lean-bound Unified Asymmetric Tau Lane (`UnifiedDecodeParityAndGovernanceSafety.lean`):
;; Under In-RAM Strided + Coalesced Root-Exact Wave-Union, both `BoundedKl (0)` and
;; `ArgmaxInvariant (1)` execute the identical `u_cap` bounded coalesced MoE kernel
;; (Row 0 0-ULP exact), so both collapse onto shared lane `0` (eliminating mid-turn
;; margin-snap tau inflation and false `eblk`), while `ZeroUlpExact (2)` (unbounded
;; experts) stays strictly isolated on lane `2`. Over-RAM preserves all 3 lanes.
(def (dflash-unified-asymmetric-tau-lane (inram-strided? : :boolean)
                                         (coal-ready? : :boolean)
                                         (cert-rank : :fixnum)) => :fixnum
  (cond
    ((and inram-strided? coal-ready?)
     (if (fx>= cert-rank 2) 2 0))
    (inram-strided? 0)
    (else
     (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2)))))

;; Pure Lean-bound Zero-Starvation Online In-RAM Coalesced ZeroUlpExact Tau Coupling:
;; While `inram-strided? && coal-ready?` and lane 2 (`ZeroUlpExact`) has `lane2-obs == 0`
;; (no live hardware measurements yet due to brief 1-wave safety snaps on narrow margins):
;;   - `B <= 2`: `u_cap` never truncates `B=2` with `stg = 0`, so `eff-tau2(2) = tau0(2)`.
;;   - `B > 2`: bounds unobserved prior by `max(tau0(B), min(tau2(B), tau0(B) * 1.12))`.
;; Once `lane2-obs >= 1`, strictly isolates live measured `tau2(B)` (zero cross-lane poisoning!).
(def (dflash-effective-inram-zero-ulp-tau
       (inram-strided? : :boolean)
       (coal-ready? : :boolean)
       (lane2-obs : :fixnum)
       (width-bucket : :fixnum)
       (tau0 : :flonum)
       (tau2 : :flonum)) => :flonum
  (let ((t0 (flmax 1.0 tau0))
        (t2 (flmax 1.0 tau2)))
    (if (and inram-strided? coal-ready? (fx<= lane2-obs 0))
      (if (fx<= width-bucket 2)
        t0
        (flmax t0 (flmin t2 (fl* t0 1.12))))
      t2)))

;; Pure Lean-bound Async Post-Commit Prefetch Coherence Guard
;; (`UnifiedDecodeParityAndGovernanceSafety.lean`: `prefetchReuseAdmissible`):
;; Admits prefetched block diffusion strictly iff valid, ticket live, anchor matches,
;; context epoch unchanged, pending stash empty, and neither stability veto nor hard escape intervened.
(def (dflash-prefetch-reuse-admissible?
       (valid? : :boolean)
       (pf-anchor : :fixnum)
       (pf-epoch : :fixnum)
       (pf-tk : :fixnum)
       (req-anchor : :fixnum)
       (req-epoch : :fixnum)
       (pending-stash : :fixnum)
       (veto-active? : :boolean)
       (hard-escape? : :boolean)) => :boolean
  (and valid?
       (fx>= pf-tk 0)
       (fx= pf-anchor req-anchor)
       (fx= pf-epoch req-epoch)
       (fx= pending-stash 0)
       (not veto-active?)
       (not hard-escape?)))

(def (dflash-init-tau-for-cert (inram-strided? : :boolean) (cert-rank : :fixnum) (width-bucket : :fixnum)) => :flonum
  (let ((eff (dflash-effective-cert-rank inram-strided? cert-rank)))
    (cond
      ((fx<= width-bucket 2)
       (if inram-strided? (dflash-init-tau-b2 #t)
         (cond ((fx= eff 0) (dflash-init-tau-b2 #f)) ((fx= eff 1) 1.75) (else 1.60))))
      ((fx<= width-bucket 4)
       (if inram-strided? (dflash-init-tau-b4 #t)
         (cond ((fx= eff 0) (dflash-init-tau-b4 #f)) ((fx= eff 1) 2.35) (else 2.55))))
      ((fx<= width-bucket 8)
       (if inram-strided? (dflash-init-tau-b8 #t)
         (cond ((fx= eff 0) (dflash-init-tau-b8 #f)) ((fx= eff 1) 3.15) (else 3.45))))
      (else
       (if inram-strided? (dflash-init-tau-b16 #t)
         (cond ((fx= eff 0) (dflash-init-tau-b16 #f)) ((fx= eff 1) 4.05) (else 4.45)))))))

;; Regime-calibrated double-monotone `tau(lane, B)` initial priors
;; (`stdDecodingInramCoalInitTauMilli` in `Std.Decoding` SSOT):
;; 4-arg calls (`shortlist-active? = #f`) preserve legacy priors identically;
;; `shortlist-active? = #t` aligns In-RAM coalesced priors with `32K_SL` `B=1` speedup
;; while keeping `4->8` quantum dark-slot fill strictly admitted (`<= 11800 bps`).
(def (dflash-init-tau-for-regime (inram-strided? : :boolean)
                                 (coal-ready? : :boolean)
                                 (cert-rank : :fixnum)
                                 (width-bucket : :fixnum)
                                 (shortlist-active? : :boolean := #f)) => :flonum
  (if (and inram-strided? coal-ready?)
    (let ((lane (dflash-asymmetric-tau-lane #t #t cert-rank)))
      (fl/ (exact->inexact (dec.inram-coal-init-tau-milli shortlist-active? lane width-bucket))
           1000.0))
    (dflash-init-tau-for-cert inram-strided? cert-rank width-bucket)))

(def (%dflash-inram-strided? prog) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and (pre-wired-expert-slab-driver? pdrv)
         (pre-wired-expert-slab-driver-inram-strided? pdrv)
         #t)))

(def (%dflash-coal-ready? prog) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and (pre-wired-expert-slab-driver? pdrv)
         (pre-wired-expert-slab-driver-coal-ready? pdrv)
         #t)))

;; Pure Lean-bound Prompt-Pinned FR-Spec Tail partition (`frspecHeadSize`):
;; preserves at least 87.5% of the shortlist (`[0 .. k-head)`) as an immutable
;; universal bilingual core while reserving `[k-head .. k-fr)` for dynamic prompt tokens.
(def (dflash-frspec-head-size (k-fr : :fixnum) (max-pin : :fixnum)) => :fixnum
  (if (and (fx>= k-fr 256) (fx>= max-pin 0) (fx<= max-pin (fxquotient k-fr 8)))
    (fx- k-fr max-pin)
    k-fr))

;; Pure Lean-bound RAM-budget-derived adaptive 64-aligned FR-Spec capacity
;; (`BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorems 1-4):
;; selects the largest 64-aligned `K_fr <= min(vocab-size, req-k, 65536)` whose
;; `Q4_0_GPU` tile footprint fits inside `ram-lim-mb - base-mb` (`S <= 32`, `<= 8` regs/thread).
(def (dflash-adaptive-frspec-k
       (vocab-size : :fixnum)
       (req-k : :fixnum)
       (ram-lim-mb : :fixnum)
       (base-mb : :fixnum)
       (hidden-dim : :fixnum)) => :fixnum
  (let* ((raw-cap     (fxmin (fxmax 0 vocab-size)
                             (fxmin 65536 (fxmax 256 (fx* (fxquotient (fxmax 0 req-k) 64) 64)))))
         (aligned-cap (fx* (fxquotient raw-cap 64) 64)))
    (if (or (fx< hidden-dim 64) (fx<= ram-lim-mb base-mb))
      (fxmin aligned-cap 256)
      (let* ((avail-bytes    (* (fx- ram-lim-mb base-mb) 1048576))
             (row-pair-bytes (* (fxquotient hidden-dim 64) 1152 2)))
        (if (<= row-pair-bytes 0)
          aligned-cap
          (let* ((fit-k (* (quotient avail-bytes row-pair-bytes) 64))
                 (eff   (fxmin aligned-cap (fxmin 65536 fit-k))))
            (if (fx>= eff 256) eff (fxmin aligned-cap 256))))))))

;; Pure Lean-bound native checkpoint block-diffusion horizon alignment
;; (`BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorem 7):
;; respects both config and checkpoint `block_size` in `{4, 8, 16}` without overrunning smaller checkpoints.
(def (dflash-effective-block-size (cfg-blk : :fixnum) (ckpt-blk : :fixnum)) => :fixnum
  (let ((raw (if (fx> ckpt-blk 0) (fxmin cfg-blk ckpt-blk) cfg-blk)))
    (cond ((fx>= raw 16) 16)
          ((fx>= raw 8)   8)
          (else           4))))

;; Pure Lean-bound Shannon Realized-Acceptance Horizon Demand (`SL-2`,
;; `dflashHorizonRealizedDemand` in `ShannonAmxShortlistRealizedHorizonAndDualGluLaw.lean`):
;; measures realized horizon demand strictly from accepted tokens `min(n-acc, prop-n)`
;; rather than dark-slot-padded `max(n-acc, prop-n - 1)`, preventing `SQ-4` `B=8` quantum
;; filling from pinning `bd=16` on waves with `n-acc <= 6` (zero tail information gain).
(def (dflash-horizon-realized-demand (n-acc : :fixnum) (prop-n : :fixnum)) => :fixnum
  (fxmax 0 (fxmin n-acc (fxmax 0 prop-n))))

;; Pure Lean-bound Above-Shannon Adaptive DFlash Block-Diffusion Horizon
;; (`Q6kTwoHalfZeroSpillAndAdaptiveDflashHorizonSafety.lean` Section 2):
;; shrinks `16 -> 8` once warmup (`obs-waves >= 4`) confirms draft demand stays
;; within `<= 6` slots (halving unused diffusion slots `8..15`), and re-expands
;; `8 -> 16` cleanly whenever saturation persists (`sat-streak >= 3`).
;; Lean-bound demand-driven initial active block size (`SC-14`, `DflashDemandHorizonWinsorTauAndSplitKOptSafety.lean`):
;; keeps GPU buffers allocated for `eff-blk` (`16`) while starting active turns at `min(8, eff-blk)`.
(def (dflash-initial-active-block-size (eff-blk : :fixnum)) => :fixnum
  (if (fx>= eff-blk 8) 8 4))

;; Lean-bound Winsorized `tau(B)` jitter-spike guard (`SC-15b`):
;; unbiased on normal waves (`raw <= 1.85 * prev`); caps transient OS/bus spikes to `max(1.5, 1.25 * prev)`.
(def (dflash-robust-tau-obs-ratio (prev-tau : :flonum) (raw-r : :flonum)) => :flonum
  (let ((cl (flmax 0.85 (flmin 6.0 raw-r))))
    (if (and (fl>= prev-tau 1.0) (fl> cl (fl* prev-tau 1.85)))
      (flmin 6.0 (flmax 1.50 (fl* prev-tau 1.25)))
      cl)))

(def (dflash-adaptive-diffusion-block-size
       (cfg-blk : :fixnum)
       (cur-blk : :fixnum)
       (max-need-k : :fixnum)
       (obs-waves : :fixnum)
       (sat-streak : :fixnum)) => :fixnum
  (let* ((top (cond ((fx>= cfg-blk 16) 16) ((fx>= cfg-blk 8) 8) (else 4)))
         (cur (fxmin top (cond ((fx>= cur-blk 16) 16) ((fx>= cur-blk 8) 8) (else 4)))))
    (cond
      ((fx<= top 8) top)
      ((fx< obs-waves 4) cur)
      ((fx<= cur 8) (if (fx>= sat-streak 3) 16 8))
      ((fx<= max-need-k 6) 8)
      (else 16))))

;; Pure Lean-bound Above-Shannon Certificate-Gated FR-Spec Shortlist LM-Head
;; (`Q6kTwoHalfZeroSpillAndAdaptiveDflashHorizonSafety.lean` Section 3):
;; admits the prompt-tail-pinned `FR-Spec` shortlist ONLY on calm `BoundedKl` /
;; `ArgmaxInvariant` waves (`cert-rank < 2`, `not hard-esc?`, `not temp-pos?`)
;; on large vocabularies (`vocab-size > 65536`, `16384 <= sl-len < vocab-size`),
;; strictly preserving full-vocab 0-ULP verification under `ZeroUlpExact` & escape.
(def (lmhead-shortlist-cert-admissible?
       (cert-rank : :fixnum)
       (hard-esc? : :boolean)
       (temp-pos? : :boolean)
       (sl-buf-valid? : :boolean)
       (sl-len : :fixnum)
       (vocab-size : :fixnum)) => :boolean
  (and (fx< cert-rank 2)
       (not hard-esc?)
       (not temp-pos?)
       sl-buf-valid?
       (fx> vocab-size 65536)
       (fx>= sl-len 16384)
       (fx< sl-len vocab-size)))

;; Pure Lean-bound Zero-Cold-Spike Shortlist 1-CB Prewarm Admission
;; (`shortlistPrewarmAdmissible` in `AboveShannonMtpVocabAndUnionCapPreservationLaw.lean`):
;; admits CPU-only In-RAM 1-CB tape prewarm for the active `FR-Spec` shortlist strictly
;; on In-RAM Strided large-vocab models with valid `sl-buf` and `16384 <= k-fr < vocab-size`.
(def (dflash-shortlist-prewarm-admissible?
       (inram-strided? : :boolean)
       (sl-buf-valid? : :boolean)
       (k-fr : :fixnum)
       (vocab-size : :fixnum)) => :boolean
  (and inram-strided?
       sl-buf-valid?
       (fx> vocab-size 65536)
       (fx>= k-fr 16384)
       (fx< k-fr vocab-size)))

(def (%build-frspec-core-set (ids : :u32vector) (k-fr : :fixnum))
  (let* ((max-pin (fxmin 1024 (fxquotient k-fr 8)))
         (k-head  (dflash-frspec-head-size k-fr max-pin))
         (lim     (fxmin k-head (u32vector-length ids)))
         (ht      (make-hash-table-eqv)))
    (do ((i 0 (fx+ i 1))) ((fx>= i lim) ht)
      (hash-put! ht (u32vector-ref ids i) #t))))

;; Pure in-place set-idempotent tail planner (`AsymmetricRegimeDecouplingSafety.lean`):
;; never modifies `[0 .. k-head)`, pins ONLY genuinely missing valid out-of-core prompt
;; tokens into `[k-head .. k-fr)` (so reordered prompts with the same vocabulary do 0 GPU work),
;; and returns `(values added-count changed?)`.
(def (dflash-plan-frspec-tail-pin! (ids : :u32vector) core-ht (k-fr : :fixnum)
                                   (vocab-size : :fixnum) ctx-toks)
  (let* ((max-pin (fxmin 1024 (fxquotient k-fr 8)))
         (k-head  (dflash-frspec-head-size k-fr max-pin))
         (tail-n  (fx- (fxmin k-fr (u32vector-length ids)) k-head)))
    (if (or (fx<= tail-n 0) (not (hash-table? core-ht)) (not (pair? ctx-toks)))
      (values 0 #f)
      (let ((cur-tail (make-hash-table-eqv))
            (seen     (make-hash-table-eqv))
            (want     (make-u32vector tail-n 0))
            (wn       0))
        (do ((i 0 (fx+ i 1))) ((fx>= i tail-n))
          (hash-put! cur-tail (u32vector-ref ids (fx+ k-head i)) #t))
        ;; Collect ONLY genuinely missing valid out-of-core tokens (most recent first)
        (let ((rev (reverse ctx-toks)))
          (let lp ((xs rev))
            (when (and (pair? xs) (fx< wn tail-n))
              (let ((tk (car xs)))
                (when (and (fixnum? tk) (fx>= tk 0) (fx< tk vocab-size)
                           (not (hash-key? core-ht tk))
                           (not (hash-key? cur-tail tk))
                           (not (hash-key? seen tk)))
                  (hash-put! seen tk #t)
                  (u32vector-set! want wn tk)
                  (set! wn (fx+ wn 1))))
              (lp (cdr xs)))))
        (if (fx<= wn 0)
          (values 0 #f)
          (let ((filled wn))
            ;; Preserve existing tail entries after the newly pinned tokens
            (do ((i 0 (fx+ i 1))) ((or (fx>= i tail-n) (fx>= filled tail-n)))
              (let ((old-tk (u32vector-ref ids (fx+ k-head i))))
                (when (and (not (hash-key? core-ht old-tk))
                           (not (hash-key? seen old-tk)))
                  (hash-put! seen old-tk #t)
                  (u32vector-set! want filled old-tk)
                  (set! filled (fx+ filled 1)))))
            (do ((i 0 (fx+ i 1))) ((fx>= i filled))
              (u32vector-set! ids (fx+ k-head i) (u32vector-ref want i)))
            (values wn #t)))))))

;; Pure Lean-bound cached diffusion tape regime & patch bounds (`dflash_cached_tape_patch_exact_sound`):
;; strictly separates `ctx < 64` (0), `64 <= ctx < 128` (`nsp = 2`, 1), and `ctx >= 128` (`nsp = 4`, 2).
(def (dflash-attn-regime-bucket (real-mtap? : :boolean) (has-splitk? : :boolean) (ctx-len : :fixnum)) => :fixnum
  (cond
    ((and real-mtap? has-splitk? (fx>= ctx-len 128)) 2)
    ((and real-mtap? has-splitk? (fx>= ctx-len 64))  1)
    (else 0)))

(def (dflash-tape-patch-safe? (tape-bytes : :fixnum) (patch-off : :fixnum)) => :boolean
  (and (fx>= patch-off 0) (fx<= (fx+ patch-off 4) tape-bytes)))

;; Pure Lean-bound immediate byte offset for `B` (slot 1 after `H` at slot 0 = 176)
;; in 256-byte `GpuDispatch` records for `mg_dflash_tap_scatter_f16`:
;; `176 + 4 * 1 = 180` (refuting the `176` dyadic-patch corruption of `H := B`!).
(def (dflash-tap-scatter-b-imm-offset) => :fixnum
  (fx+ 176 (fx* 4 1)))


;; Pure Lean-bound active-vs-cooldown `B=1` commit stash policy:
;; Lazy `B=1` tap stashing amortizes grounding while DFlash is in cooldown,
;; loop-vetoed, lacks a valid next anchor, OR before `clean-diff-ms-ewma` is calibrated
;; (preventing Wave-0 prefetch from starving `clean-diff-ms-ewma` at `0.0`!).
;; Once calibrated and active (`next-anchor >= 0`, zero cooldown, zero veto), immediate
;; 1-CB fused async ground + async diffusion prefetch overlaps with host stability/SSE/poll work.
(def (dflash-commit-should-stash-b1?
       (n-acc : :fixnum)
       (next-anchor : :fixnum)
       (roi-in-cooldown? : :boolean)
       (inner-cd-rem : :fixnum)
       (veto-cd-rem : :fixnum)
       (has-room? : :boolean)
       (clean-obs-calibrated? : :boolean := #t)
       (last-wave-eblk? : :boolean := #f)) => :boolean
  (and (fx= n-acc 1)
       has-room?
       (or last-wave-eblk?
           (not clean-obs-calibrated?)
           roi-in-cooldown?
           (fx> inner-cd-rem 0)
           (fx> veto-cd-rem 0)
           (fx< next-anchor 0))))

;; Pure Lean-bound 1-CB fused async ground + block-diffusion prefetch admissibility
;; (`FusedPrefetchQ5ZshiftAndYuanxuConvergenceSafety.lean` +
;;  `Q6kLmHeadHotPkMoeGqaVgrpAndPrefetchStallSafety.lean` Theorems 10-12):
;; Admits ANY `1 <= n-acc <= +dflash-ground-chunk-rows+` outside active veto/ROI cooldown,
;; EXCEPT when the immediately preceding proposal was entropy-blocked (`last-wave-eblk? = #t`)
;; and `n-acc <= 1` (where launching fused diffusion would stall the next B=1 wave in Metal's
;; serial FIFO queue; falls back to zero-diffusion `0.05ms` lazy B=1 stash).
(def (dflash-fused-ground-diffusion-admissible?
       (has-weights? : :boolean) (real-mtap? : :boolean)
       (n-acc : :fixnum) (max-chunk-rows : :fixnum)
       (next-anchor : :fixnum) (pending-stash : :fixnum)
       (veto-cd : :fixnum) (roi-cooldown? : :boolean)
       (ctx-len : :fixnum) (block-size : :fixnum) (max-ctx : :fixnum)
       (last-wave-eblk? : :boolean := #f)
       (preempted-by-aux? : :boolean := #f)) => :boolean
  (let ((eff-ctx (if (dflash-ground-rebase-needed? ctx-len n-acc block-size max-ctx) 0 ctx-len)))
    (and has-weights? real-mtap?
         (not preempted-by-aux?)
         (fx> n-acc 0) (fx<= n-acc max-chunk-rows)
         (fx>= next-anchor 0)
         (fx= pending-stash 0) (fx= veto-cd 0) (not roi-cooldown?)
         (not (and last-wave-eblk? (fx<= n-acc 1)))
         (fx<= (fx+ eff-ctx (fx+ n-acc block-size)) max-ctx))))

;; Pure Lean-bound tap-hamming readback coherence with in-flight async/fused CBs:
;; healthy waves skip (`'skip`) with 0 GPU stall; periodic/saddle waves drain (`'drain-then-read`).
(def (dflash-tap-hamming-in-flight-action
       (freeze-ema? : :boolean)
       (pending-ground-in-flight? : :boolean)
       (fused-prefetch-in-flight? : :boolean)) => :symbol
  (if (or pending-ground-in-flight? fused-prefetch-in-flight?)
    (if freeze-ema? 'drain-then-read 'skip)
    'read-direct))


;; Pure Lean-bound Strided Healthy-Wave Tap Observer (`shannon_catastrophic_roi_fast_exit_strided_tap_and_oopp_compile_prime_sound`):
;; ALWAYS samples immediately when `periodic? = #t` (zero-delay recurrence check) or `not ema-init?` (wave-0 EMA init);
;; on healthy waves (`periodic? = #f` and `ema-init? = #t`), strides GPU D2H readbacks by `stride` (default 8 -> -87.5% stalls).
(def (dflash-tap-hamming-sample-admissible?
       (periodic? : :boolean)
       (ema-init? : :boolean)
       (wave-idx : :fixnum)
       (stride : :fixnum := 8)) => :boolean
  (or periodic?
      (not ema-init?)
      (fx< wave-idx 0)
      (fx= (fxmodulo wave-idx (fxmax 1 stride)) 0)))


;; Unbiased Renewal-Reward realized cost per token (`E[T] / E[N]`):
;; single source of truth delegating to `speculative-roi-gate-renewal-reward-cost`.
(def (dflash-renewal-reward-ms-per-tok (sum-time-ms : :flonum) (sum-toks : :flonum)) => :flonum
  (speculative-roi-gate-renewal-reward-cost (flmax 0.5 sum-time-ms) sum-toks))

;; Pure Lean-bound Hardware-Aligned Stepped `tau(B)` Buckets
;; (`LiveGovernanceSunkCostTriParityAndTauStepSafety.lean` Theorems 4-8):
;; maps verify width `B` strictly onto exact GPU kernel tile tiers (`2`, `3..4`, `5..8`, `>= 9`)
;; with ZERO off-by-one cross-tier poisoning (`B=3` never writes `b2`; `B=5` never writes `b4`).
(def (dflash-hw-tau-bucket (B : :fixnum)) => :fixnum
  (dec.hw-tau-bucket B))

;; Monotone hardware-stepped `tau(B)` query matching exact tile-tier ceilings
;; (`B=5..8` priced honestly at `e8` instead of linear under-pricing `(e4+e8)/2`).
(def (dflash-stepped-tau-for-width
       (B : :fixnum) (t2 : :flonum) (t4 : :flonum) (t8 : :flonum) (t16 : :flonum)) => :flonum
  (let* ((e16 (flmax 1.0 t16))
         (e8  (flmin e16 (flmax 1.0 t8)))
         (e4  (flmin e8  (flmax 1.0 t4)))
         (e2  (flmin e4  (flmax 1.0 t2)))
         (bk  (dflash-hw-tau-bucket B)))
    (cond
      ((fx= bk 0)  1.0)
      ((fx= bk 2)  e2)
      ((fx= bk 4)  e4)
      ((fx= bk 8)  e8)
      ((fx<= B 16) e16)
      (else (fl+ e16 (fl* 0.12 (exact->inexact (fx- B 16))))))))

;; Pure Lean-bound Two-Stage In-RAM Pre-Draft Gate & Beyond-Bandwidth Entropy Governance
;; (`Q6kBk128SingleReadAndEntropyGatedPrefetchSafety.lean` Section 4):
;; - `dflash-fused-prefetch-entropy-admissible?`: suppresses doomed speculative diffusion
;;   prefetch behind `commit-wave!` when `live-h-mbits > 1950`.
;; - `dflash-shannon-predraft-h-cap-mbits`: monotone non-increasing pre-draft Shannon
;;   ceiling in `tau(2)` (`2100 mbits` at `tau(2) <= 1.35`, `1750 mbits` at `tau(2) >= 1.50`).
;; - `dflash-inram-eblk-next-state` / `dflash-inram-eblk-pause-wakeup?`: bounded `<= 3`-wave
;;   In-RAM consecutive-`eblk` short pause (`trigger=3, pause=3`), waking immediately at
;;   `live-h-mbits <= 900`.
(def +dflash-inram-unprefetched-h-gate-mbits+ 2100)
(def +dflash-prefetch-h-gate-mbits+           1950)
(def +dflash-inram-eblk-trigger-count+        3)
(def +dflash-inram-eblk-pause-waves+          3)
(def +dflash-inram-eblk-wake-h-mbits+         900)

(def (dflash-fused-prefetch-entropy-admissible?
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)) => :boolean
  (or (not live-h-valid?)
      (fx<= live-h-mbits +dflash-prefetch-h-gate-mbits+)))

(def (dflash-shannon-predraft-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (dec.predraft-h-cap-mbits tau2-milli))

(def (dflash-prefetch-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (dec.prefetch-h-cap-mbits tau2-milli))

(def (dflash-prefetch-launch-admissible?
       (preempted-by-aux? : :boolean)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (tau2-milli : :fixnum)) => :boolean
  (dec.prefetch-launch-admissible?
    preempted-by-aux? live-h-valid? live-h-mbits tau2-milli))

(def (dflash-roi-observe-admissible?
       (inram-strided? : :boolean)
       (verified? : :boolean)
       (force-unthrottled? : :boolean)) => :boolean
  (dec.roi-observe-admissible?
    inram-strided? verified? force-unthrottled?))

(def (dflash-horizon-saturated? (need-k : :fixnum) (cur-blk : :fixnum)) => :boolean
  (dec.horizon-saturated? need-k cur-blk))

(def (dflash-next-horizon-sat-streak
       (need-k : :fixnum) (cur-blk : :fixnum) (prev-streak : :fixnum)) => :fixnum
  (dec.next-horizon-sat-streak need-k cur-blk prev-streak))

(def (dflash-b1-t1-calibration-mode
       (cold? : :boolean)
       (sl-capable? : :boolean)
       (df-sl? : :boolean)
       (sl-calibrated? : :boolean)
       (obs-count : :fixnum)) => :symbol
  (dec.b1-t1-calibration-mode
    cold? sl-capable? df-sl? sl-calibrated? obs-count))

(def (dflash-inram-eblk-next-state (is-eblk? : :boolean) (consec : :fixnum))
  (if (not is-eblk?)
    (values 0 0)
    (let ((nc (fx+ (fxmax 0 consec) 1)))
      (if (fx>= nc +dflash-inram-eblk-trigger-count+)
        (values 0 +dflash-inram-eblk-pause-waves+)
        (values nc 0)))))

;; Pure Lean-bound Adaptive Bounded Exponential In-RAM Eblk Backoff
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 14-20):
;; delegates strictly to Tier-1 `Std.Decoding` SSOT (`trigger = 2`, `3 -> 6 -> 12` ramp).
(def (dflash-inram-eblk-backoff-next
       (is-eblk? : :boolean) (consec : :fixnum) (cur-pause : :fixnum))
  (dec.inram-eblk-backoff-next is-eblk? consec cur-pause))

;; Pure Lean-bound Vectorized 4-Wide BF16 Grounding Width Bucket & Admissibility
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 1-6).
(def (dflash-bf16-ground-width-bucket (g : :fixnum)) => :fixnum
  (dec.bf16-ground-width-bucket g))

(def (dflash-bf16-ground-rows-per-tg (bucket : :fixnum)) => :fixnum
  (dec.bf16-ground-rows-per-tg bucket))

(def (dflash-bf16-v4-admissible? (has-v4-pso? : :boolean) (K : :fixnum)) => :boolean
  (dec.bf16-v4-admissible? has-v4-pso? K))

;; Pure Lean-bound Symmetric Direct-B=1 Baseline ROI Accounting
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 7-11):
;; Over-RAM returns exact `raw-b1-ms`; In-RAM adds bounded amortized grounding cost
;; `min(ground-unit-ms, raw-b1-ms / 4)` so `SpeculativeRoiGate` compares symmetric work.
(def (dflash-symmetric-roi-base-b1-ms
       (inram-strided? : :boolean) (raw-b1-ms : :flonum) (ground-unit-ms : :flonum)) => :flonum
  (if (not inram-strided?)
    raw-b1-ms
    (let* ((raw-us (fxmax 0 (inexact->exact (round (fl* (flmax 0.0 raw-b1-ms) 1000.0)))))
           (gr-us  (fxmax 0 (inexact->exact (round (fl* (flmax 0.0 ground-unit-ms) 1000.0)))))
           (eff-us (dec.symmetric-roi-base-b1-us #t raw-us gr-us)))
      (fl/ (exact->inexact eff-us) 1000.0))))

;; Pure Lean-bound Async Stash-Cap Serial FIFO Flush Admissibility
;; (`VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean` Theorems 12-13).
(def (dflash-async-stash-cap-flush-admissible?
       (real-mtap? : :boolean) (same-fifo-queue? : :boolean)
       (drained-before-acc-idx? : :boolean)
       (pending-stash : :fixnum) (stash-cap : :fixnum)) => :boolean
  (dec.async-stash-cap-flush-admissible?
    real-mtap? same-fifo-queue? drained-before-acc-idx? pending-stash stash-cap))

(def (dflash-inram-eblk-pause-wakeup?
       (pause-rem : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)) => :boolean
  (and (fx> pause-rem 0)
       live-h-valid?
       (fx<= live-h-mbits +dflash-inram-eblk-wake-h-mbits+)))

;; Pure Lean-bound Prefetch-Preserving Multi-Aux Graft Arbitration, Tree Spine-Capacity
;; Right-Censoring, Spine-Preserving Fork Allocation, Probation-Preserving Eblk Wakeup,
;; and BF16 V4 Ground Max-Chunk-4 Striping wrappers delegating 1-to-1 to `Std.Decoding`.
(def (dflash-aux-preempt-admissible?
       (aux-n : :fixnum) (df-cap : :fixnum)
       (df-on? : :boolean) (df-pf-hit? : :boolean)
       (df-not-in-cd? : :boolean) (aux-cand? : :boolean)) => :boolean
  (dec.aux-preempt-dflash-admissible?
    aux-n df-cap df-on? df-pf-hit? df-not-in-cd? aux-cand?))

(def (dflash-tree-spine-capacity (prop-n : :fixnum) (br-cnt : :fixnum)) => :fixnum
  (dec.tree-spine-capacity prop-n br-cnt))

(def (dflash-spine-preserving-max-forks (p01-milli : :fixnum) (allow-branch? : :boolean)) => :fixnum
  (dec.spine-preserving-max-forks p01-milli allow-branch?))

(def (dflash-inram-eblk-wakeup-h-cap (backoff-cur : :fixnum)) => :fixnum
  (dec.inram-eblk-wakeup-h-cap backoff-cur))

(def (dflash-inram-eblk-probation-wakeup?
       (pause-rem : :fixnum) (backoff-cur : :fixnum)
       (live-h-valid? : :boolean) (live-h-mbits : :fixnum)) => :boolean
  (dec.inram-eblk-probation-wakeup? pause-rem backoff-cur live-h-valid? live-h-mbits))

(def (dflash-inram-eblk-probation-wakeup-state
       (consec-blocks : :fixnum) (backoff-cur : :fixnum))
  (dec.inram-eblk-probation-wakeup-state consec-blocks backoff-cur))

(def (dflash-bf16-ground-max-chunk (v4-ready? : :boolean) (K : :fixnum)) => :fixnum
  (dec.bf16-ground-max-chunk v4-ready? K))

(def (dflash-inram-unprefetched-predraft-admissible?
       (prefetch-hit? : :boolean)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (pre-draft-skips : :fixnum)
       (canary-interval : :fixnum)
       (force-unthrottled? : :boolean := #f)
       (h-cap-mbits : :fixnum := +dflash-inram-unprefetched-h-gate-mbits+)) => :boolean
  (or force-unthrottled?
      prefetch-hit?
      (not live-h-valid?)
      (and (fx> canary-interval 0) (fx>= pre-draft-skips canary-interval))
      (fx<= live-h-mbits h-cap-mbits)))

;; Pure Lean-bound OOPP-Compacted DFlash Post-Chunk Window (`CE-SW-4` in
;; `InRamSilenceWarmAndPostOoppClosureLaw.lean`):
;; On flat prefill, preserves full `max(64, base-win)`. On OOPP-compacted prefill
;; (`oopp-enabled? = #t`), bounds the trailing sync window to `min(bw, max(64, tail-len))`
;; so interior 4K chunks (`[2048..3072)`) stay 100% N=2 async double-buffered without
;; firing a redundant DFlash rebase immediately overwritten by the final tail chunk.
(def (dflash-effective-post-chunk-window
       (oopp-enabled? : :boolean)
       (base-win : :fixnum)
       (tail-len : :fixnum := 256)) => :fixnum
  (let ((bw (fxmax 64 base-win)))
    (if oopp-enabled?
      (fxmin bw (fxmax 64 tail-len))
      bw)))

;; Pure Lean-bound prefill-overlapped FR-Spec tail planning guard (`ST-4`,
;; `frspecAsyncPlanAdmissible` in `ShannonTileSolverAndParallelBpeWaveLaw.lean`):
;; admits asynchronous read-only tail-pinning on `WSDeque` Actors strictly when
;; `n-toks > 0`, `tail-n > 0`, and `commit-barrier-depth == 0`.
(def (dflash-frspec-async-plan-admissible?
       (n-toks : :fixnum)
       (tail-n : :fixnum)
       (commit-barrier-depth : :fixnum)) => :boolean
  (and (fx> n-toks 0) (fx> tail-n 0) (fx= commit-barrier-depth 0)))

;; Pure Lean-bound focal-facts TTFT deferral guard (`ST-4`, `focalFactsAsyncDeferAdmissible`):
;; when ICS performed zero archival (`archived-snips-count == 0`) AND early prefill-overlapped
;; corpus seeding already ran (`preseeded? = #t`), skip synchronous `pb-await-seed!` +
;; `model-session-encode-text` on 2048-char `focal-texts` before Wave 0!
(def (focal-facts-async-defer-admissible?
       (archived-snips-count : :fixnum)
       (preseeded? : :boolean)) => :boolean
  (and (fx= archived-snips-count 0) preseeded?))

;; Pure Lean-bound DFlash-owned MoE `v_n = 1` pure-B=1 admission (`SQ-1`,
;; `dflashMoePureB1Admissible` in `ShannonQuantumDecodeAndZeroWasteLaw.lean`):
;; routes skipped/blocked `v_n = 1` MoE waves directly to zero-overhead `direct-b1`
;; instead of padding them with Jacobi lookahead slots (`effN = 3`, `> 2.1x` slower).
(def (dflash-moe-pure-b1-admissible?
       (v-n : :fixnum)
       (esc-active? : :boolean)
       (budget : :fixnum)
       (has-slot? : :boolean)
       (mtp-admitted? : :boolean)
       (has-moe? : :boolean)
       (dflash-on? : :boolean)
       (canary-due? : :boolean)) => :boolean
  (and (fx= v-n 1)
       (not esc-active?)
       (not canary-due?)
       (or (fx= budget 0)
           (and has-slot? (not mtp-admitted?))
           (and has-moe? dflash-on?))))

;; Pure Lean-bound isolated `B=1` FIFO pre-drain guard (`SQ-4`,
;; `dflashB1PreDrainRequired` in `ShannonQuantumDecodeAndZeroWasteLaw.lean`):
;; drains any in-flight async DFlash FIFO CB strictly before sampling `t-b1-0`
;; so stale prefetch/ground latency never inflates `t1-ms-ewma`.
;; Pure Lean-bound Multi-Turn DFlash Prefill KV Coherence & Turn-Start Horizon Reset (`EC-1`,
;; `ShannonDflashTurnCoherenceSafeSpmAndFusedDfaLaw.lean`):
;; - `dflash-chunk-stale-rollback-required?`: purges stale prior-turn KV `>= chunk-c0` before
;; Lean-bound turn coherence & horizon preservation (`EC-1` / `SL-2`).
(def (dflash-chunk-stale-rollback-required? (df-abs-end : :fixnum) (chunk-c0 : :fixnum)) => :boolean
  (fx< (fxmax 0 chunk-c0) (fxmax 0 df-abs-end)))

(def (dflash-prefill-sync-rollback-required?
       (chunk-grounded-this-turn? : :boolean) (df-abs-end : :fixnum) (saved-toks : :fixnum)) => :boolean
  (and (not chunk-grounded-this-turn?) (fx< (fxmax 0 saved-toks) (fxmax 0 df-abs-end))))

(def (dflash-turn-horizon-preserved-block-size (cur-blk : :fixnum) (max-blk : :fixnum)) => :fixnum
  (if (fx> cur-blk 0) (fxmin cur-blk (fxmax cur-blk max-blk)) (fxmax 4 max-blk)))

(def (dflash-b1-pre-drain-required?
       (has-dflash? : :boolean) (prefetch-live? : :boolean) (pending-ground-live? : :boolean)) => :boolean
  (and has-dflash? (or prefetch-live? pending-ground-live?)))

;; Lean-bound Dual-Horizon Warm-Prime (`RFC-0007` `SC-1a`, `DflashDualHorizonSplitkAndSensorSafety.lean`).
(def (dflash-warm-prime-block-sizes (cur-bd : :fixnum) (max-bd : :fixnum)) => :list
  (let ((hi (fxmax 1 max-bd)) (c (fxmax 1 (fxmin cur-bd (fxmax 1 max-bd)))))
    (cond
      ((fx>= hi 16) (if (or (fx= c 8) (fx= c 16)) '(8 16) (list c 8 16)))
      ((fx>= hi 8)  (if (fx< c 8) (list c 8) '(8)))
      (else (list c)))))

;; Lean-bound Deterministic Split-K `Q4_0_GPU` Linear MMA (`RFC-0007` `SC-1b`): `S * g * N * 4 <= sk-buf-bytes`.
(def (dflash-splitk-linear-splits
       (pk? : :boolean) (has-sk-psos? : :boolean) (sk-buf-bytes : :fixnum)
       (N : :fixnum) (K : :fixnum) (g : :fixnum)) => :fixnum
  (if (and pk? has-sk-psos? (fx>= g 1) (fx<= g 16) (fx> N 0) (fx> K 0)
           (fx= (fxmodulo K 64) 0) (fx<= (fxquotient (fx+ N 63) 64) 48) (fx>= (fxquotient K 64) 32))
    (let ((base-bytes (* g (* N 4))))
      (cond ((<= (* 4 base-bytes) sk-buf-bytes) 4)
            ((<= (* 2 base-bytes) sk-buf-bytes) 2)
            (else 1)))
    1))

;; Lean-bound Fused Dual QK-RMSNorm Admission (`RFC-0007` `SC-4`).
(def (dflash-dual-qknorm-admissible?
       (p-dual : :fixnum) (wn-q : :fixnum) (wn-k : :fixnum)
       (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)) => :boolean
  (and (fx>= p-dual 0) (fx>= wn-q 0) (fx>= wn-k 0)
       (fx> n-q 0) (fx> n-kv 0) (fx> hd 0) (fx<= hd 256)))

