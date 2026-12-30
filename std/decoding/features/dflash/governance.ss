;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 `Std.Decoding` DFlash Governance, Tau-Regime Priors, FR-Spec
;;; Tail-Pinning Planner, 1-CB Fused Ground+Diffusion Admissibility, & Tap-
;;; Hamming Coherence Policy (`std/decoding/features/dflash/governance.ss`).
;;;
;;; Strictly Tier-1 pure Gerbil Scheme: ZERO `runtime/`, ZERO `kernel/`,
;;; ZERO `models/`, ZERO `server/`, ZERO C/FFI, ZERO GPU handles.

(import (prefix-in "../../objects.ss" dec.)
        (prefix-in "../../funcs.ss" fn.))

(export
  ground-rebase-needed?
  effective-cal-scale
  fifo-pipeline-safe?
  async-ground-write-safe?
  pure-verify-wave-ms
  topk-splitk-count
  tree-node-cold-byte-admissible?
  warm-splitk-ctx
  warm-calibration-clean-ms
  clean-obs-update-admissible?
  clean-obs-next-ewma
  init-tau-b2
  init-tau-b4
  init-tau-b8
  init-tau-b16
  effective-cert-rank
  asymmetric-tau-lane
  unified-asymmetric-tau-lane
  effective-inram-zero-ulp-tau
  prefetch-reuse-admissible?
  decoupled-wide-draft-admissible?
  decoupled-draft-block-size
  decoupled-verify-cap
  commit-should-stash-b1?
  fused-ground-diffusion-admissible?
  tap-hamming-in-flight-action
  tap-hamming-sample-admissible?
  init-tau-for-cert
  init-tau-for-regime
  frspec-head-size
  adaptive-frspec-k
  draft-frspec-k
  logits-buf-bytes
  effective-block-size
  initial-active-block-size
  horizon-realized-demand
  adaptive-diffusion-block-size
  super-wave-block-size
  bellman-horizon-block-size
  ucb-effective-tau16
  robust-tau-obs-ratio
  lmhead-shortlist-cert-admissible?
  shortlist-prewarm-admissible?
  build-frspec-core-set
  plan-frspec-tail-pin!
  attn-regime-bucket
  tape-patch-safe?
  tap-scatter-b-imm-offset
  renewal-reward-ms-per-tok
  hw-tau-bucket
  stepped-tau-for-width
  inram-unprefetched-predraft-admissible?
  fused-prefetch-entropy-admissible?
  shannon-predraft-h-cap-mbits
  effective-predraft-tau-milli
  prefetch-h-cap-mbits
  prefetch-launch-admissible?
  roi-observe-admissible?
  horizon-saturated?
  next-horizon-sat-streak
  b1-t1-calibration-mode
  inram-eblk-next-state
  inram-eblk-backoff-next
  inram-eblk-pause-wakeup?
  bf16-ground-width-bucket
  bf16-ground-rows-per-tg
  bf16-v4-admissible?
  symmetric-roi-base-b1-ms
  async-stash-cap-flush-admissible?
  aux-preempt-admissible?
  tree-spine-capacity
  spine-preserving-max-forks
  inram-eblk-wakeup-h-cap
  inram-eblk-probation-wakeup?
  inram-eblk-probation-wakeup-state
  bf16-ground-max-chunk
  target-lmhead-shortlist-admissible?
  target-lmhead-batch-shortlist-admissible?
  oov-tail-repack-admissible?
  frspec-dynamic-head-size
  frspec-pack-slice-plan
  spine-tip-extension-admissible?
  fresh-turn-calibration-reset-required?
  kv-regime-contraction-detected?
  kv-regime-tau-damp
  effective-post-chunk-window
  frspec-async-plan-admissible?
  focal-facts-async-defer-admissible?
  moe-pure-b1-admissible?
  b1-pre-drain-required?
  chunk-stale-rollback-required?
  prefill-sync-rollback-required?
  turn-horizon-preserved-block-size
  warm-prime-block-sizes
  splitk-linear-splits
  dual-qknorm-admissible?
  ground-layer-kv-slice-bytes
  ground-layer-kv-offset
  ground-layer-sk-slice-offset)

(def (ground-rebase-needed? (ctx-len : :fixnum) (g : :fixnum)
                            (block-size : :fixnum) (max-ctx : :fixnum)) => :boolean
  (and (fx> block-size 0)
       (fx<= (fx* 2 block-size) max-ctx)
       (fx> (fx+ (fx+ (fxmax 0 ctx-len) (fxmax 0 g)) block-size) max-ctx)))

(def (%cal-scale-milli (emp-p-milli : :fixnum)) => :fixnum
  (if (fx>= emp-p-milli 650) 1000 (fxquotient (fx* (fxmax 0 emp-p-milli) 1000) 650)))

(def (effective-cal-scale (emp-p-milli : :fixnum) (total-blocks : :fixnum)) => :flonum
  (if (fx>= total-blocks 4)
    1.0
    (fl/ (:- (exact->inexact (%cal-scale-milli emp-p-milli)) :flonum) 1000.0)))

(def (fifo-pipeline-safe?
       (same-fifo-queue? : :boolean) (flush-seq : :fixnum)
       (bar-seq : :fixnum) (stash-n : :fixnum) (host-waits : :fixnum)) => :boolean
  (and same-fifo-queue?
       (fx> stash-n 0)
       (fx< flush-seq bar-seq)
       (fx= host-waits 1)))

(def (async-ground-write-safe?
       (pending-tk-valid? : :boolean)
       (needs-acc-idx-write? : :boolean)
       (drained-before-write? : :boolean)) => :boolean
  (or (not needs-acc-idx-write?)
      (not pending-tk-valid?)
      drained-before-write?))

(def (pure-verify-wave-ms (t-ver0-us : :flonum) (t-ver1-us : :flonum)) => :flonum
  (flmax 1.0 (fl/ (flmax 0.0 (fl- t-ver1-us t-ver0-us)) 1000.0)))

(def (topk-splitk-count (k-fr : :fixnum)) => :fixnum
  (fn.clamp-fx (fn.ceil-div-fx (fxmax 1 k-fr) 2048) 1 32))

(def (tree-node-cold-byte-admissible?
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
  (if (or inram-strided? (fx<= depth 0))
    #t
    (let* ((pi-bps (fxmax 0 (fxmin 10000 (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 prob)) 10000.0))))))
           (d-cold (if is-fork? d-cold-fork d-cold-spine))
           (dc     (max 0 delta-compute-bytes))
           (dm     (max 0 d-cold))
           (eb     (max 0 exp-bytes))
           (rho    (max 0 rho-tier-bps))
           (lhs    (* (max 0 pi-bps) (max 0 base-bytes) 10000))
           (rhs    (* (max 0 min-gain-bps) (+ (* dc 10000) (* dm eb rho)))))
      (>= lhs rhs))))

(def (warm-splitk-ctx (real-mtap? : :boolean) (max-ctx : :fixnum) (block-size : :fixnum)) => :fixnum
  (if (and real-mtap? (fx>= max-ctx (fx+ 128 block-size))) 128 0))

(def (warm-calibration-clean-ms
       (pass1-ms : :flonum) (pass2-ms : :flonum) (pass3-ms : :flonum)) => :flonum
  (cond
    ((and (fl> pass2-ms 0.01) (fl> pass3-ms 0.01))
     (flmax 0.01 (flmin pass2-ms pass3-ms)))
    ((fl> pass3-ms 0.01) (flmax 0.01 pass3-ms))
    ((fl> pass2-ms 0.01) (flmax 0.01 pass2-ms))
    ((fl> pass1-ms 0.01) (flmax 0.01 pass1-ms))
    (else 0.0)))

(def (clean-obs-update-admissible? (tape-hit? : :boolean) (had-pend? : :boolean)) => :boolean
  (and tape-hit? (not had-pend?)))

(def (clean-obs-next-ewma
       (prev-ms : :flonum)
       (waited-ms : :flonum)
       (tape-hit? : :boolean)
       (had-pend? : :boolean)
       (reuse? : :boolean)) => :flonum
  (let ((w (flmax 0.01 waited-ms)))
    (if (or reuse? (not (clean-obs-update-admissible? tape-hit? had-pend?)))
      prev-ms
      (cond
        ((fl<= prev-ms 0.01) w)
        ((fl> w (fl* 2.5 prev-ms)) prev-ms)
        ((fl< w prev-ms) (fl+ (fl* 0.50 prev-ms) (fl* 0.50 w)))
        (else (fl+ (fl* 0.75 prev-ms) (fl* 0.25 w)))))))

(def (init-tau-b2 (inram-strided? : :boolean)) => :flonum (if inram-strided? 1.25 1.55))
(def (init-tau-b4 (inram-strided? : :boolean)) => :flonum (if inram-strided? 1.70 2.05))
(def (init-tau-b8 (inram-strided? : :boolean)) => :flonum (if inram-strided? 2.40 2.70))
(def (init-tau-b16 (inram-strided? : :boolean)) => :flonum (if inram-strided? 2.90 3.55))

(def (effective-cert-rank (inram-strided? : :boolean) (cert-rank : :fixnum)) => :fixnum
  (if inram-strided?
    0
    (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2))))

(def (asymmetric-tau-lane (inram-strided? : :boolean)
                          (coal-ready? : :boolean)
                          (cert-rank : :fixnum)) => :fixnum
  (if (and inram-strided? (not coal-ready?))
    0
    (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2))))

(def (unified-asymmetric-tau-lane (inram-strided? : :boolean)
                                  (coal-ready? : :boolean)
                                  (cert-rank : :fixnum)) => :fixnum
  (cond
    ((and inram-strided? coal-ready?)
     (if (fx>= cert-rank 2) 2 0))
    (inram-strided? 0)
    (else
     (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2)))))

(def (effective-inram-zero-ulp-tau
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

(def (prefetch-reuse-admissible?
       (valid? : :boolean)
       (pf-anchor : :fixnum)
       (pf-epoch : :fixnum)
       (pf-tk : :fixnum)
       (req-anchor : :fixnum)
       (req-epoch : :fixnum)
       (pending-stash : :fixnum)
       (veto-active? : :boolean)
       (hard-escape? : :boolean)
       (pf-bd : :fixnum := 0)
       (req-bd : :fixnum := 0)) => :boolean
  (and valid?
       (fx>= pf-tk 0)
       (fx= pf-anchor req-anchor)
       (fx= pf-epoch req-epoch)
       (fx= pending-stash 0)
       (not veto-active?)
       (not hard-escape?)
       (or (fx<= req-bd 0) (fx= pf-bd req-bd))))

;; Pure Lean-bound Decoupled Wide-Block Async Drafting & Adaptive Verify-Width Laws
;; (`DecoupledWideDraftAdaptiveVerifyLaw.lean`):
;; keeps In-RAM async background drafting at `16` (`0 B` extra RAM) so per-wave
;; renewal selection observes the live 15-slot survival curve before choosing verify width.
(def (decoupled-wide-draft-admissible?
       (inram-strided? : :boolean)
       (max-blk : :fixnum)
       (raw-verify-cap : :fixnum)) => :boolean
  (and inram-strided? (fx>= max-blk 16) (fx> raw-verify-cap 8)))

(def (decoupled-draft-block-size
       (inram-strided? : :boolean)
       (max-blk : :fixnum)
       (cur-blk : :fixnum)
       (raw-verify-cap : :fixnum)) => :fixnum
  (cond
    ((decoupled-wide-draft-admissible? inram-strided? max-blk raw-verify-cap) 16)
    ((fx>= max-blk 8) (if (and (fx>= cur-blk 16) (fx>= max-blk 16)) 16 8))
    (else 4)))

(def (decoupled-verify-cap
       (inram-strided? : :boolean)
       (active-bd : :fixnum)
       (raw-cap : :fixnum)
       (cliff-cap : :fixnum)) => :fixnum
  (let ((rc (fxmax 1 raw-cap))
        (cc (fxmax 1 cliff-cap)))
    (if (and inram-strided? (fx>= active-bd 16) (fx> rc 8))
      (fxmin rc active-bd)
      (fxmin cc rc))))

(def (init-tau-for-cert (inram-strided? : :boolean) (cert-rank : :fixnum) (width-bucket : :fixnum)) => :flonum
  (let ((eff (effective-cert-rank inram-strided? cert-rank)))
    (cond
      ((fx<= width-bucket 2)
       (if inram-strided? (init-tau-b2 #t)
         (cond ((fx= eff 0) (init-tau-b2 #f)) ((fx= eff 1) 1.75) (else 1.60))))
      ((fx<= width-bucket 4)
       (if inram-strided? (init-tau-b4 #t)
         (cond ((fx= eff 0) (init-tau-b4 #f)) ((fx= eff 1) 2.35) (else 2.55))))
      ((fx<= width-bucket 8)
       (if inram-strided? (init-tau-b8 #t)
         (cond ((fx= eff 0) (init-tau-b8 #f)) ((fx= eff 1) 3.15) (else 3.45))))
      (else
       (if inram-strided? (init-tau-b16 #t)
         (cond ((fx= eff 0) (init-tau-b16 #f)) ((fx= eff 1) 4.05) (else 4.45)))))))

(def (init-tau-for-regime (inram-strided? : :boolean)
                          (coal-ready? : :boolean)
                          (cert-rank : :fixnum)
                          (width-bucket : :fixnum)
                          (shortlist-active? : :boolean := #f)) => :flonum
  (if (and inram-strided? coal-ready?)
    (let ((lane (asymmetric-tau-lane #t #t cert-rank)))
      (fl/ (exact->inexact (dec.inram-coal-init-tau-milli shortlist-active? lane width-bucket))
           1000.0))
    (init-tau-for-cert inram-strided? cert-rank width-bucket)))

(def (frspec-head-size (k-fr : :fixnum) (max-pin : :fixnum)) => :fixnum
  (if (and (fx>= k-fr 256) (fx>= max-pin 0) (fx<= max-pin (fxquotient k-fr 8)))
    (fx- k-fr max-pin)
    k-fr))

(def (adaptive-frspec-k
       (vocab-size : :fixnum)
       (req-k : :fixnum)
       (ram-lim-mb : :fixnum)
       (base-mb : :fixnum)
       (hidden-dim : :fixnum)) => :fixnum
  (dec.frspec-adaptive-k-v2 vocab-size req-k ram-lim-mb base-mb hidden-dim))

(def (draft-frspec-k
       (k-target   : :fixnum)
       (vocab-size : :fixnum)
       (draft-cap  : :fixnum := 65536)) => :fixnum
  (fn.dflash-draft-frspec-k k-target vocab-size draft-cap))

(def (logits-buf-bytes
       (block-size : :fixnum)
       (kfr-draft  : :fixnum)) => :fixnum
  (fn.dflash-logits-buf-bytes block-size kfr-draft))

(def (target-lmhead-shortlist-admissible?
       (cert-rank : :fixnum)
       (hard-esc? : :boolean)
       (temp-pos? : :boolean)
       (sl-buf-valid? : :boolean)
       (certified-zero-ulp? : :boolean)
       (sl-len : :fixnum)
       (vocab-size : :fixnum)) => :boolean
  (dec.target-lmhead-shortlist-coverage-admissible?
    cert-rank hard-esc? temp-pos? sl-buf-valid? certified-zero-ulp? sl-len vocab-size))

(def (target-lmhead-batch-shortlist-admissible?
       (batch-size : :fixnum)
       (cert-rank : :fixnum)
       (hard-esc? : :boolean)
       (temp-pos? : :boolean)
       (sl-buf-valid? : :boolean)
       (certified-zero-ulp? : :boolean)
       (sl-len : :fixnum)
       (vocab-size : :fixnum)) => :boolean
  (dec.target-lmhead-batch-shortlist-admissible?
    batch-size cert-rank hard-esc? temp-pos? sl-buf-valid? certified-zero-ulp? sl-len vocab-size))

(def (oov-tail-repack-admissible?
       (has-packed-fr? : :boolean)
       (tail-slice-supported? : :boolean)
       (prefetch-active? : :boolean)
       (cooldown-rem : :fixnum)
       (pending-count : :fixnum)
       (waves-since-repack : :fixnum)) => :boolean
  (dec.oov-tail-repack-admissible?
    has-packed-fr? tail-slice-supported? prefetch-active?
    cooldown-rem pending-count waves-since-repack))

(def (frspec-dynamic-head-size (k-fr : :fixnum)) => :fixnum
  (dec.frspec-dynamic-head-size k-fr))

(def (frspec-pack-slice-plan (k-fr : :fixnum) (k-head : :fixnum) (tail-only? : :boolean))
  (dec.frspec-pack-slice-plan k-fr k-head tail-only?))

(def (spine-tip-extension-admissible?
       (dn : :fixnum)
       (df-cap : :fixnum)
       (tip-idx : :fixnum)
       (ext-len : :fixnum)
       (match-len : :fixnum)
       (tau-base-milli : :fixnum)
       (tau-ext-milli : :fixnum)
       (in-code? : :boolean)) => :boolean
  (dec.spine-tip-extension-admissible?
    dn df-cap tip-idx ext-len match-len tau-base-milli tau-ext-milli in-code?))

(def (fresh-turn-calibration-reset-required?
       (saved-toks : :fixnum) (old-pos : :fixnum)) => :boolean
  (dec.fresh-turn-calibration-reset-required? saved-toks old-pos))

(def (kv-regime-contraction-detected?
       (old-pos : :fixnum) (new-pos : :fixnum)) => :boolean
  (dec.kv-regime-contraction-detected? old-pos new-pos))

(def (kv-regime-tau-damp
       (cur-tau : :flonum) (prior-tau : :flonum)
       (old-pos : :fixnum) (new-pos : :fixnum)) => :flonum
  (let* ((cm (inexact->exact (round (fl* (flmax 1.0 cur-tau) 1000.0))))
         (pm (inexact->exact (round (fl* (flmax 1.0 prior-tau) 1000.0))))
         (dm (dec.kv-regime-tau-damp-milli cm pm old-pos new-pos)))
    (fl/ (exact->inexact dm) 1000.0)))

(def (effective-block-size (cfg-blk : :fixnum) (ckpt-blk : :fixnum)) => :fixnum
  (let ((raw (if (fx> ckpt-blk 0) (fxmin cfg-blk ckpt-blk) cfg-blk)))
    (cond ((fx>= raw 16) 16)
          ((fx>= raw 8)   8)
          (else           4))))

(def (horizon-realized-demand (n-acc : :fixnum) (prop-n : :fixnum)) => :fixnum
  (fxmax 0 (fxmin n-acc (fxmax 0 prop-n))))

(def (initial-active-block-size (eff-blk : :fixnum)) => :fixnum
  (if (fx>= eff-blk 8) 8 4))

(def (robust-tau-obs-ratio (prev-tau : :flonum) (raw-r : :flonum)) => :flonum
  (let ((cl (flmax 0.85 (flmin 6.0 raw-r))))
    (if (and (fl>= prev-tau 1.0) (fl> cl (fl* prev-tau 1.85)))
      (flmin 6.0 (flmax 1.50 (fl* prev-tau 1.25)))
      cl)))

(def (adaptive-diffusion-block-size
       (cfg-blk : :fixnum)
       (cur-blk : :fixnum)
       (max-need-k : :fixnum)
       (obs-waves : :fixnum)
       (sat-streak : :fixnum)
       (max-verify-cap : :fixnum := 0)) => :fixnum
  (let* ((top (dec.dead-token-horizon-cap cfg-blk max-verify-cap))
         (cur (fxmin top (cond ((fx>= cur-blk 16) 16) ((fx>= cur-blk 8) 8) (else 4)))))
    (cond
      ((fx<= top 8) top)
      ((fx< obs-waves 4) cur)
      ((fx<= cur 8) (if (fx>= sat-streak 3) 16 8))
      ((fx<= max-need-k 6) 8)
      (else 16))))

;; Sustained-saturation B=16 super-wave block-size transition
;; (`DualHorizonSuperWaveAndCoreCalibratedQuantumLaw.lean` Section 2):
;; escalates `8 -> 16` only on sustained saturation (`sat-streak >= 3`, 24 consecutive
;; exact tokens) once `obs-waves >= 2`, and demotes `16 -> 8` immediately on the first
;; wave whose realized demand fits within `B=8` (`max-need-k <= 8`).
(def (super-wave-block-size
       (cfg-blk : :fixnum)
       (cur-blk : :fixnum)
       (max-need-k : :fixnum)
       (obs-waves : :fixnum)
       (sat-streak : :fixnum)
       (max-verify-cap : :fixnum := 0)) => :fixnum
  (let* ((top (dec.dead-token-horizon-cap cfg-blk max-verify-cap))
         (cur (fxmin top (cond ((fx>= cur-blk 16) 16) ((fx>= cur-blk 8) 8) (else 4)))))
    (cond
      ((fx<= top 8) top)
      ((fx< obs-waves 2) cur)
      ((fx<= cur 8) (if (fx>= sat-streak 3) 16 8))
      ((fx<= max-need-k 8) 8)
      (else 16))))

;; Optimistic UCB lower-confidence bound for an uncalibrated `B=16` arm:
;; active ONLY on the single cold-arm probe when `active-bd >= 16` and `tau16`
;; has not yet been silicon-measured (`tau16-calibrated? = #f`), preventing a
;; stale pessimistic `tau16` prior from vetoing the probe inside `build-entropy-tree!`.
;; Immediately reverts to exact silicon `tau16` (`0` bias) once `tau16-calibrated? = #t`.
(def (ucb-effective-tau16
       (tau8 : :flonum)
       (tau16 : :flonum)
       (active-bd : :fixnum)
       (tau16-calibrated? : :boolean)) => :flonum
  (let* ((t8  (flmax 1.0 tau8))
         (t16 (flmax t8 tau16)))
    (if (and (fx>= active-bd 16) (not tau16-calibrated?))
      (flmax t8 (flmin t16 (fl* t8 1.12)))
      t16)))

;; Exact Bellman Geometric Renewal-Reward horizon transition with Jensen convexity
;; bonus (`E[N(16)] / E[N(8)] = 1 + p^8` vs `(tau16 + c_d) / (tau8 + c_d)`) and
;; zero-prior-starvation single-wave cold-arm calibration when `tau16` has not yet
;; been silicon-measured (`tau16-calibrated? = #f` and `emp-p >= 0.80`, `max-need-k >= 6`):
;; promotes `8 -> 16` once empirical acceptance `emp-p >= 0.80` makes `B=16`
;; renewal-reward profitable (or on sustained saturation `sat-streak >= 2`),
;; stays strictly at `B=8` on moderate/low acceptance (e.g. `p ~ 0.65`), and
;; demotes `16 -> 8` with hysteresis when both realized demand and `emp-p` drop.
(def (bellman-horizon-block-size
       (cfg-blk : :fixnum)
       (cur-blk : :fixnum)
       (max-need-k : :fixnum)
       (obs-waves : :fixnum)
       (sat-streak : :fixnum)
       (emp-p : :flonum)
       (tau8 : :flonum)
       (tau16 : :flonum)
       (c-draft : :flonum)
       (max-verify-cap : :fixnum := 0)
       (tau16-calibrated? : :boolean := #t)) => :fixnum
  (let* ((top (dec.dead-token-horizon-cap cfg-blk max-verify-cap))
         (cur (fxmin top (cond ((fx>= cur-blk 16) 16) ((fx>= cur-blk 8) 8) (else 4)))))
    (cond
      ((fx<= top 8) top)
      ((fx< obs-waves 2) cur)
      (else
       (let* ((p    (flmax 0.0 (flmin 0.999 emp-p)))
              (p2   (fl* p p))
              (p4   (fl* p2 p2))
              (p8   (fl* p4 p4))
              (gain (fl+ 1.0 p8))
              (cd   (flmax 0.0 (flmin 2.0 c-draft)))
              (t8   (flmax 1.0 tau8))
              (t16  (flmax t8 tau16))
              (cost (fl/ (fl+ t16 cd) (fl+ t8 cd))))
         (if (fx<= cur 8)
           (if (or (fx>= sat-streak 2)
                   (and (fx>= obs-waves 2)
                        (fl>= p 0.74)
                        (fl> gain (fl* 0.94 cost)))
                   (and (not tau16-calibrated?)
                        (fx>= obs-waves 2)
                        (fl>= p 0.70)
                        (fx>= max-need-k 4)))
             16
             8)
           (if (and (fx<= max-need-k 6)
                    (or (fl< p 0.66)
                        (fl< gain (fl* 0.80 cost))))
             8
             16)))))))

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

(def (shortlist-prewarm-admissible?
       (inram-strided? : :boolean)
       (sl-buf-valid? : :boolean)
       (k-fr : :fixnum)
       (vocab-size : :fixnum)) => :boolean
  (and inram-strided?
       sl-buf-valid?
       (fx> vocab-size 65536)
       (fx>= k-fr 16384)
       (fx< k-fr vocab-size)))

(def (build-frspec-core-set (ids : :u32vector) (k-fr : :fixnum))
  (let* ((k-head  (dec.frspec-dynamic-head-size k-fr))
         (lim     (fxmin k-head (u32vector-length ids)))
         (ht      (make-hash-table-eqv)))
    (do ((i 0 (fx+ i 1))) ((fx>= i lim) ht)
      (hash-put! ht (u32vector-ref ids i) #t))))

(def (plan-frspec-tail-pin! (ids : :u32vector) core-ht (k-fr : :fixnum)
                            (vocab-size : :fixnum) ctx-toks
                            (k-fr-target : :fixnum := -1))
  (let* ((vlen    (u32vector-length ids))
         (eff-tgt (if (fx> k-fr-target k-fr) (fxmin k-fr-target vlen) (fxmin k-fr vlen)))
         (eff-drf (fxmin k-fr eff-tgt))
         (k-head  (dec.frspec-dynamic-head-size eff-drf))
         (tail-n  (fx- eff-drf k-head)))
    (if (or (fx<= tail-n 0) (not (hash-table? core-ht)) (not (pair? ctx-toks)))
      (values 0 #f)
      (let ((cur-tail (make-hash-table-eqv))
            (seen     (make-hash-table-eqv))
            (want     (make-u32vector tail-n 0))
            (wn       0))
        (do ((i 0 (fx+ i 1))) ((fx>= i tail-n))
          (hash-put! cur-tail (u32vector-ref ids (fx+ k-head i)) #t))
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
          (let ((filled wn)
                (evicted (make-u32vector wn 0))
                (ev-n 0))
            (do ((i 0 (fx+ i 1))) ((fx>= i tail-n))
              (let ((old-tk (u32vector-ref ids (fx+ k-head i))))
                (when (and (not (hash-key? core-ht old-tk))
                           (not (hash-key? seen old-tk)))
                  (if (fx< filled tail-n)
                    (begin
                      (hash-put! seen old-tk #t)
                      (u32vector-set! want filled old-tk)
                      (set! filled (fx+ filled 1)))
                    (when (fx< ev-n wn)
                      (u32vector-set! evicted ev-n old-tk)
                      (set! ev-n (fx+ ev-n 1)))))))
            ;; Duplicate-free swap invariant (`TieredBilingualDraftShortlistAndStageSlotTailClosureLaw.lean`):
            ;; if any newly pinned token already resides in target-only suffix `[eff-drf .. eff-tgt)`,
            ;; swap that suffix slot with a unique evicted draft-tail token so `[0 .. eff-tgt)` stays injective.
            (when (and (fx> eff-tgt eff-drf) (fx> ev-n 0))
              (let ((want-ht (make-hash-table-eqv))
                    (ev-i 0))
                (do ((r 0 (fx+ r 1))) ((fx>= r wn))
                  (hash-put! want-ht (u32vector-ref want r) #t))
                (do ((j eff-drf (fx+ j 1))) ((or (fx>= j eff-tgt) (fx>= ev-i ev-n)))
                  (let ((st (u32vector-ref ids j)))
                    (when (hash-key? want-ht st)
                      (u32vector-set! ids j (u32vector-ref evicted ev-i))
                      (set! ev-i (fx+ ev-i 1)))))))
            (do ((i 0 (fx+ i 1))) ((fx>= i filled))
              (u32vector-set! ids (fx+ k-head i) (u32vector-ref want i)))
            (values wn #t)))))))

(def (attn-regime-bucket (real-mtap? : :boolean) (has-splitk? : :boolean) (ctx-len : :fixnum)) => :fixnum
  (cond
    ((and real-mtap? has-splitk? (fx>= ctx-len 128)) 2)
    ((and real-mtap? has-splitk? (fx>= ctx-len 64))  1)
    (else 0)))

(def (tape-patch-safe? (tape-bytes : :fixnum) (patch-off : :fixnum)) => :boolean
  (and (fx>= patch-off 0) (fx<= (fx+ patch-off 4) tape-bytes)))

(def (tap-scatter-b-imm-offset) => :fixnum
  (fx+ 176 (fx* 4 1)))

(def (commit-should-stash-b1?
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

(def (fused-ground-diffusion-admissible?
       (has-weights? : :boolean) (real-mtap? : :boolean)
       (n-acc : :fixnum) (max-chunk-rows : :fixnum)
       (next-anchor : :fixnum) (pending-stash : :fixnum)
       (veto-cd : :fixnum) (roi-cooldown? : :boolean)
       (ctx-len : :fixnum) (block-size : :fixnum) (max-ctx : :fixnum)
       (last-wave-eblk? : :boolean := #f)
       (preempted-by-aux? : :boolean := #f)) => :boolean
  (let ((eff-ctx (if (ground-rebase-needed? ctx-len n-acc block-size max-ctx) 0 ctx-len)))
    (and has-weights? real-mtap?
         (not preempted-by-aux?)
         (fx> n-acc 0) (fx<= n-acc max-chunk-rows)
         (fx>= next-anchor 0)
         (fx= pending-stash 0) (fx= veto-cd 0) (not roi-cooldown?)
         (not (and last-wave-eblk? (fx<= n-acc 1)))
         (fx<= (fx+ eff-ctx (fx+ n-acc block-size)) max-ctx))))

(def (tap-hamming-in-flight-action
       (freeze-ema? : :boolean)
       (pending-ground-in-flight? : :boolean)
       (fused-prefetch-in-flight? : :boolean)) => :symbol
  (if (or pending-ground-in-flight? fused-prefetch-in-flight?)
    (if freeze-ema? 'drain-then-read 'skip)
    'read-direct))

(def (tap-hamming-sample-admissible?
       (periodic? : :boolean)
       (ema-init? : :boolean)
       (wave-idx : :fixnum)
       (stride : :fixnum := 8)) => :boolean
  (or periodic?
      (not ema-init?)
      (fx< wave-idx 0)
      (fx= (fxmodulo wave-idx (fxmax 1 stride)) 0)))

(def (renewal-reward-ms-per-tok (sum-time-ms : :flonum) (sum-toks : :flonum)) => :flonum
  (fl/ (flmax 0.5 sum-time-ms) (flmax 1.0 sum-toks)))

(def (hw-tau-bucket (B : :fixnum)) => :fixnum
  (dec.hw-tau-bucket B))

(def (stepped-tau-for-width
       (B : :fixnum) (t2 : :flonum) (t4 : :flonum) (t8 : :flonum) (t16 : :flonum)) => :flonum
  (let* ((e16 (flmax 1.0 t16))
         (e8  (flmin e16 (flmax 1.0 t8)))
         (e4  (flmin e8  (flmax 1.0 t4)))
         (e2  (flmin e4  (flmax 1.0 t2)))
         (bk  (hw-tau-bucket B)))
    (cond
      ((fx= bk 0)  1.0)
      ((fx= bk 2)  e2)
      ((fx= bk 4)  e4)
      ((fx= bk 8)  e8)
      ((fx<= B 16) e16)
      (else (fl+ e16 (fl* 0.12 (exact->inexact (fx- B 16))))))))

(def +inram-unprefetched-h-gate-mbits+ 2100)
(def +prefetch-h-gate-mbits+           1950)
(def +inram-eblk-trigger-count+           3)
(def +inram-eblk-pause-waves+             3)
(def +inram-eblk-wake-h-mbits+          900)

(def (fused-prefetch-entropy-admissible?
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)) => :boolean
  (or (not live-h-valid?)
      (fx<= live-h-mbits +prefetch-h-gate-mbits+)))

(def (shannon-predraft-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (dec.predraft-h-cap-mbits tau2-milli))

(def (effective-predraft-tau-milli (tau2-milli : :fixnum)
                                   (tau8-milli : :fixnum)
                                   (block-size : :fixnum)) => :fixnum
  (dec.effective-predraft-tau-milli tau2-milli tau8-milli block-size))

(def (prefetch-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (dec.prefetch-h-cap-mbits tau2-milli))

(def (prefetch-launch-admissible?
       (preempted-by-aux? : :boolean)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (tau2-milli : :fixnum)) => :boolean
  (dec.prefetch-launch-admissible?
    preempted-by-aux? live-h-valid? live-h-mbits tau2-milli))

(def (roi-observe-admissible?
       (inram-strided? : :boolean)
       (verified? : :boolean)
       (force-unthrottled? : :boolean)) => :boolean
  (dec.roi-observe-admissible?
    inram-strided? verified? force-unthrottled?))

(def (horizon-saturated? (need-k : :fixnum) (cur-blk : :fixnum)) => :boolean
  (dec.horizon-saturated? need-k cur-blk))

(def (next-horizon-sat-streak
       (need-k : :fixnum) (cur-blk : :fixnum) (prev-streak : :fixnum)) => :fixnum
  (dec.next-horizon-sat-streak need-k cur-blk prev-streak))

(def (b1-t1-calibration-mode
       (cold? : :boolean)
       (sl-capable? : :boolean)
       (df-sl? : :boolean)
       (sl-calibrated? : :boolean)
       (obs-count : :fixnum)) => :symbol
  (dec.b1-t1-calibration-mode
    cold? sl-capable? df-sl? sl-calibrated? obs-count))

(def (inram-eblk-next-state (is-eblk? : :boolean) (consec : :fixnum))
  (if (not is-eblk?)
    (values 0 0)
    (let ((nc (fx+ (fxmax 0 consec) 1)))
      (if (fx>= nc +inram-eblk-trigger-count+)
        (values 0 +inram-eblk-pause-waves+)
        (values nc 0)))))

(def (inram-eblk-backoff-next
       (is-eblk? : :boolean) (consec : :fixnum) (cur-pause : :fixnum))
  (dec.inram-eblk-backoff-next is-eblk? consec cur-pause))

(def (bf16-ground-width-bucket (g : :fixnum)) => :fixnum
  (dec.bf16-ground-width-bucket g))

(def (bf16-ground-rows-per-tg (bucket : :fixnum)) => :fixnum
  (dec.bf16-ground-rows-per-tg bucket))

(def (bf16-v4-admissible? (has-v4-pso? : :boolean) (K : :fixnum)) => :boolean
  (dec.bf16-v4-admissible? has-v4-pso? K))

(def (symmetric-roi-base-b1-ms
       (inram-strided? : :boolean) (raw-b1-ms : :flonum) (ground-unit-ms : :flonum)) => :flonum
  (if (not inram-strided?)
    raw-b1-ms
    (let* ((raw-us (fxmax 0 (inexact->exact (round (fl* (flmax 0.0 raw-b1-ms) 1000.0)))))
           (gr-us  (fxmax 0 (inexact->exact (round (fl* (flmax 0.0 ground-unit-ms) 1000.0)))))
           (eff-us (dec.symmetric-roi-base-b1-us #t raw-us gr-us)))
      (fl/ (exact->inexact eff-us) 1000.0))))

(def (async-stash-cap-flush-admissible?
       (real-mtap? : :boolean) (same-fifo-queue? : :boolean)
       (drained-before-acc-idx? : :boolean)
       (pending-stash : :fixnum) (stash-cap : :fixnum)) => :boolean
  (dec.async-stash-cap-flush-admissible?
    real-mtap? same-fifo-queue? drained-before-acc-idx? pending-stash stash-cap))

(def (inram-eblk-pause-wakeup?
       (pause-rem : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)) => :boolean
  (and (fx> pause-rem 0)
       live-h-valid?
       (fx<= live-h-mbits +inram-eblk-wake-h-mbits+)))

(def (aux-preempt-admissible?
       (aux-n : :fixnum) (df-cap : :fixnum)
       (df-on? : :boolean) (df-pf-hit? : :boolean)
       (df-not-in-cd? : :boolean) (aux-cand? : :boolean)) => :boolean
  (dec.aux-preempt-dflash-admissible?
    aux-n df-cap df-on? df-pf-hit? df-not-in-cd? aux-cand?))

(def (tree-spine-capacity (prop-n : :fixnum) (br-cnt : :fixnum)) => :fixnum
  (dec.tree-spine-capacity prop-n br-cnt))

(def (spine-preserving-max-forks (p01-milli : :fixnum) (allow-branch? : :boolean)) => :fixnum
  (dec.spine-preserving-max-forks p01-milli allow-branch?))

(def (inram-eblk-wakeup-h-cap (backoff-cur : :fixnum)) => :fixnum
  (dec.inram-eblk-wakeup-h-cap backoff-cur))

(def (inram-eblk-probation-wakeup?
       (pause-rem : :fixnum) (backoff-cur : :fixnum)
       (live-h-valid? : :boolean) (live-h-mbits : :fixnum)) => :boolean
  (dec.inram-eblk-probation-wakeup? pause-rem backoff-cur live-h-valid? live-h-mbits))

(def (inram-eblk-probation-wakeup-state
       (consec-blocks : :fixnum) (backoff-cur : :fixnum))
  (dec.inram-eblk-probation-wakeup-state consec-blocks backoff-cur))

(def (bf16-ground-max-chunk (v4-ready? : :boolean) (K : :fixnum)) => :fixnum
  (dec.bf16-ground-max-chunk v4-ready? K))

(def (inram-unprefetched-predraft-admissible?
       (prefetch-hit? : :boolean)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (pre-draft-skips : :fixnum)
       (canary-interval : :fixnum)
       (force-unthrottled? : :boolean := #f)
       (h-cap-mbits : :fixnum := +inram-unprefetched-h-gate-mbits+)) => :boolean
  (or force-unthrottled?
      prefetch-hit?
      (not live-h-valid?)
      (and (fx> canary-interval 0) (fx>= pre-draft-skips canary-interval))
      (fx<= live-h-mbits h-cap-mbits)))

(def (effective-post-chunk-window
       (oopp-enabled? : :boolean)
       (base-win : :fixnum)
       (tail-len : :fixnum := 256)) => :fixnum
  (let ((bw (fxmax 64 base-win)))
    (if oopp-enabled?
      (fxmin bw (fxmax 64 tail-len))
      bw)))

(def (frspec-async-plan-admissible?
       (n-toks : :fixnum)
       (tail-n : :fixnum)
       (commit-barrier-depth : :fixnum)) => :boolean
  (and (fx> n-toks 0) (fx> tail-n 0) (fx= commit-barrier-depth 0)))

(def (focal-facts-async-defer-admissible?
       (archived-snips-count : :fixnum)
       (preseeded? : :boolean)) => :boolean
  (and (fx= archived-snips-count 0) preseeded?))

(def (moe-pure-b1-admissible?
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

(def (chunk-stale-rollback-required? (df-abs-end : :fixnum) (chunk-c0 : :fixnum)) => :boolean
  (fx< (fxmax 0 chunk-c0) (fxmax 0 df-abs-end)))

(def (prefill-sync-rollback-required?
       (chunk-grounded-this-turn? : :boolean) (df-abs-end : :fixnum) (saved-toks : :fixnum)) => :boolean
  (and (not chunk-grounded-this-turn?) (fx< (fxmax 0 saved-toks) (fxmax 0 df-abs-end))))

(def (turn-horizon-preserved-block-size (cur-blk : :fixnum) (max-blk : :fixnum)) => :fixnum
  (cond
    ((fx<= cur-blk 0) (fxmax 4 max-blk))
    ((fx>= max-blk 8) (fxmin max-blk (fxmax 8 cur-blk)))
    (else (fxmin max-blk cur-blk))))

(def (b1-pre-drain-required?
       (has-dflash? : :boolean) (prefetch-live? : :boolean) (pending-ground-live? : :boolean)) => :boolean
  (and has-dflash? (or prefetch-live? pending-ground-live?)))

(def (warm-prime-block-sizes (cur-bd : :fixnum) (max-bd : :fixnum)) => :list
  (let ((hi (fxmax 1 max-bd)) (c (fxmax 1 (fxmin cur-bd (fxmax 1 max-bd)))))
    (cond
      ((fx>= hi 16) (if (or (fx= c 8) (fx= c 16)) '(8 16) (list c 8 16)))
      ((fx>= hi 8)  (if (fx< c 8) (list c 8) '(8)))
      (else (list c)))))

(def (splitk-linear-splits
       (pk? : :boolean) (has-sk-psos? : :boolean) (sk-buf-bytes : :fixnum)
       (N : :fixnum) (K : :fixnum) (g : :fixnum)) => :fixnum
  (if (and pk? has-sk-psos? (fx>= g 1) (fx<= g 16) (fx> N 0) (fx> K 0)
           (fx= (fxmodulo K 64) 0) (fx<= (fxquotient (fx+ N 63) 64) 48) (fx>= (fxquotient K 64) 32))
    (let ((base-bytes (* g (* N 4))))
      (cond ((<= (* 4 base-bytes) sk-buf-bytes) 4)
            ((<= (* 2 base-bytes) sk-buf-bytes) 2)
            (else 1)))
    1))

(def (dual-qknorm-admissible?
       (p-dual : :fixnum) (wn-q : :fixnum) (wn-k : :fixnum)
       (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)) => :boolean
  (and (fx>= p-dual 0) (fx>= wn-q 0) (fx>= wn-k 0)
       (fx> n-q 0) (fx> n-kv 0) (fx> hd 0) (fx<= hd 256)))

;; Pure Lean-bound Per-Layer Disjoint Ground Scratch Slice Layout
;; (`MultiSlicePatchDagAndActuatorCacheLaw.lean` Section 2):
;; Gives each DFlash ground layer `l in [0..n-layers-1]` a pairwise-disjoint byte slice
;; inside `ctx-kv-tmp-bid` (and `sk-partial-bid` when capacity fits) so all `n-layers`
;; execute concurrently under `MTLDispatchTypeConcurrent` with zero WAW/WAR stalls.
(def (ground-layer-kv-slice-bytes (max-chunk : :fixnum) (kvdim : :fixnum)) => :fixnum
  (fx* (fxmax 1 max-chunk) (fx* (fx* 2 (fxmax 1 kvdim)) 4)))

(def (ground-layer-kv-offset (layer-idx : :fixnum) (max-chunk : :fixnum) (kvdim : :fixnum)) => :fixnum
  (fx* (fxmax 0 layer-idx) (ground-layer-kv-slice-bytes max-chunk kvdim)))

;; Returns 256B-aligned per-layer byte offset inside `sk-partial-bid` when all `n-layers`
;; disjoint slices fit within `sk-partial-bytes`, or `-1` to serialize safely on shared scratch.
(def (ground-layer-sk-slice-offset
       (layer-idx : :fixnum) (n-layers : :fixnum)
       (g : :fixnum) (n-out : :fixnum) (splits : :fixnum) (sk-partial-bytes : :fixnum)) => :fixnum
  (let* ((nl     (fxmax 1 n-layers))
         (slice  (fx* (fxmax 1 g) (fx* (fxmax 1 n-out) (fx* (fxmax 1 splits) 4))))
         (stride (fx* (fxquotient (fx+ slice 255) 256) 256)))
    (if (and (fx>= layer-idx 0) (fx< layer-idx nl) (<= (* nl stride) sk-partial-bytes))
      (fx* layer-idx stride)
      -1)))
