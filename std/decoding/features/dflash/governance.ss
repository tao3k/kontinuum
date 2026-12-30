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
        (prefix-in "../../funcs.ss" fn.)
        "governance-horizon-and-shortlist.ss")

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
