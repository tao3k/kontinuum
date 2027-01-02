;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 `Std.Decoding` DFlash Horizon, Bellman Renewal-Reward,
;;; FR-Spec Shortlist Tail-Pinning, 1-CB Fused Ground+Diffusion, Entropy/Eblk
;;; Governance, & Disjoint Ground Scratch Slice Layout
;;; (`std/decoding/features/dflash/governance-horizon-and-shortlist.ss`),
;;; split from `std/decoding/features/dflash/governance.ss`.

(import (prefix-in "../../objects.ss" dec.))

(export
  ground-rebase-needed?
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
  commit-should-stash-b1?
  fused-ground-diffusion-admissible?
  tap-hamming-in-flight-action
  tap-hamming-sample-admissible?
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

(declare (block) (standard-bindings) (extended-bindings))

(def +inram-unprefetched-h-gate-mbits+ 2100)
(def +prefetch-h-gate-mbits+           1950)
(def +inram-eblk-trigger-count+           3)
(def +inram-eblk-pause-waves+             3)
(def +inram-eblk-wake-h-mbits+          900)

(def (ground-rebase-needed? (ctx-len : :fixnum) (g : :fixnum)
                            (block-size : :fixnum) (max-ctx : :fixnum)) => :boolean
  (and (fx> block-size 0)
       (fx<= (fx* 2 block-size) max-ctx)
       (fx> (fx+ (fx+ (fxmax 0 ctx-len) (fxmax 0 g)) block-size) max-ctx)))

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
       (cfg-blk : :fixnum) (cur-blk : :fixnum) (max-need-k : :fixnum)
       (obs-waves : :fixnum) (sat-streak : :fixnum)
       (max-verify-cap : :fixnum := 0)) => :fixnum
  (let* ((top (dec.dead-token-horizon-cap cfg-blk max-verify-cap))
         (cur (fxmin top (cond ((fx>= cur-blk 16) 16) ((fx>= cur-blk 8) 8) (else 4)))))
    (cond
      ((fx<= top 8) top)
      ((fx< obs-waves 4) cur)
      ((fx<= cur 8) (if (fx>= sat-streak 3) 16 8))
      ((fx<= max-need-k 6) 8)
      (else 16))))

;; Sustained-saturation B=16 super-wave block-size transition.
(def (super-wave-block-size
       (cfg-blk : :fixnum) (cur-blk : :fixnum) (max-need-k : :fixnum)
       (obs-waves : :fixnum) (sat-streak : :fixnum)
       (max-verify-cap : :fixnum := 0)) => :fixnum
  (let* ((top (dec.dead-token-horizon-cap cfg-blk max-verify-cap))
         (cur (fxmin top (cond ((fx>= cur-blk 16) 16) ((fx>= cur-blk 8) 8) (else 4)))))
    (cond
      ((fx<= top 8) top)
      ((fx< obs-waves 2) cur)
      ((fx<= cur 8) (if (fx>= sat-streak 3) 16 8))
      ((fx<= max-need-k 8) 8)
      (else 16))))

;; Optimistic UCB lower-confidence bound for an uncalibrated `B=16` arm.
(def (ucb-effective-tau16
       (tau8 : :flonum) (tau16 : :flonum)
       (active-bd : :fixnum) (tau16-calibrated? : :boolean)) => :flonum
  (let* ((t8  (flmax 1.0 tau8))
         (t16 (flmax t8 tau16)))
    (if (and (fx>= active-bd 16) (not tau16-calibrated?))
      (flmax t8 (flmin t16 (fl* t8 1.12)))
      t16)))

;; Exact Bellman Geometric Renewal-Reward horizon transition with Jensen convexity bonus.
(def (bellman-horizon-block-size
       (cfg-blk : :fixnum) (cur-blk : :fixnum) (max-need-k : :fixnum)
       (obs-waves : :fixnum) (sat-streak : :fixnum) (emp-p : :flonum)
       (tau8 : :flonum) (tau16 : :flonum) (c-draft : :flonum)
       (max-verify-cap : :fixnum := 0) (tau16-calibrated? : :boolean := #t)) => :fixnum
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
                   (and (fx>= obs-waves 2) (fl>= p 0.74) (fl> gain (fl* 0.94 cost)))
                   (and (not tau16-calibrated?) (fx>= obs-waves 2) (fl>= p 0.70) (fx>= max-need-k 4)))
             16 8)
           (if (and (fx<= max-need-k 6)
                    (or (fl< p 0.66) (fl< gain (fl* 0.80 cost))))
             8 16)))))))

(def (lmhead-shortlist-cert-admissible?
       (cert-rank : :fixnum) (hard-esc? : :boolean) (temp-pos? : :boolean)
       (sl-buf-valid? : :boolean) (sl-len : :fixnum) (vocab-size : :fixnum)) => :boolean
  (and (fx< cert-rank 2) (not hard-esc?) (not temp-pos?) sl-buf-valid?
       (fx> vocab-size 65536) (fx>= sl-len 16384) (fx< sl-len vocab-size)))

(def (shortlist-prewarm-admissible?
       (inram-strided? : :boolean) (sl-buf-valid? : :boolean)
       (k-fr : :fixnum) (vocab-size : :fixnum)) => :boolean
  (and inram-strided? sl-buf-valid? (fx> vocab-size 65536) (fx>= k-fr 16384) (fx< k-fr vocab-size)))

(def (build-frspec-core-set (ids : :u32vector) (k-fr : :fixnum))
  (let* ((k-head (dec.frspec-dynamic-head-size k-fr))
         (lim    (fxmin k-head (u32vector-length ids)))
         (ht     (make-hash-table-eqv)))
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
        (let lp ((xs (reverse ctx-toks)))
          (when (and (pair? xs) (fx< wn tail-n))
            (let ((tk (car xs)))
              (when (and (fixnum? tk) (fx>= tk 0) (fx< tk vocab-size)
                         (not (hash-key? core-ht tk))
                         (not (hash-key? cur-tail tk))
                         (not (hash-key? seen tk)))
                (hash-put! seen tk #t)
                (u32vector-set! want wn tk)
                (set! wn (fx+ wn 1))))
            (lp (cdr xs))))
        (if (fx<= wn 0)
          (values 0 #f)
          (let ((filled wn) (evicted (make-u32vector wn 0)) (ev-n 0))
            (do ((i 0 (fx+ i 1))) ((fx>= i tail-n))
              (let ((old-tk (u32vector-ref ids (fx+ k-head i))))
                (when (and (not (hash-key? core-ht old-tk)) (not (hash-key? seen old-tk)))
                  (if (fx< filled tail-n)
                    (begin (hash-put! seen old-tk #t)
                           (u32vector-set! want filled old-tk)
                           (set! filled (fx+ filled 1)))
                    (when (fx< ev-n wn)
                      (u32vector-set! evicted ev-n old-tk)
                      (set! ev-n (fx+ ev-n 1)))))))
            (when (and (fx> eff-tgt eff-drf) (fx> ev-n 0))
              (let ((want-ht (make-hash-table-eqv)) (ev-i 0))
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
       (n-acc : :fixnum) (next-anchor : :fixnum) (roi-in-cooldown? : :boolean)
       (inner-cd-rem : :fixnum) (veto-cd-rem : :fixnum) (has-room? : :boolean)
       (clean-obs-calibrated? : :boolean := #t) (last-wave-eblk? : :boolean := #f)) => :boolean
  (and (fx= n-acc 1) has-room?
       (or last-wave-eblk? (not clean-obs-calibrated?) roi-in-cooldown?
           (fx> inner-cd-rem 0) (fx> veto-cd-rem 0) (fx< next-anchor 0))))

(def (fused-ground-diffusion-admissible?
       (has-weights? : :boolean) (real-mtap? : :boolean)
       (n-acc : :fixnum) (max-chunk-rows : :fixnum)
       (next-anchor : :fixnum) (pending-stash : :fixnum)
       (veto-cd : :fixnum) (roi-cooldown? : :boolean)
       (ctx-len : :fixnum) (block-size : :fixnum) (max-ctx : :fixnum)
       (last-wave-eblk? : :boolean := #f) (preempted-by-aux? : :boolean := #f)) => :boolean
  (let ((eff-ctx (if (ground-rebase-needed? ctx-len n-acc block-size max-ctx) 0 ctx-len)))
    (and has-weights? real-mtap? (not preempted-by-aux?)
         (fx> n-acc 0) (fx<= n-acc max-chunk-rows) (fx>= next-anchor 0)
         (fx= pending-stash 0) (fx= veto-cd 0) (not roi-cooldown?)
         (not (and last-wave-eblk? (fx<= n-acc 1)))
         (fx<= (fx+ eff-ctx (fx+ n-acc block-size)) max-ctx))))

(def (tap-hamming-in-flight-action
       (freeze-ema? : :boolean) (pending-ground-in-flight? : :boolean)
       (fused-prefetch-in-flight? : :boolean)) => :symbol
  (if (or pending-ground-in-flight? fused-prefetch-in-flight?)
    (if freeze-ema? 'drain-then-read 'skip)
    'read-direct))

(def (tap-hamming-sample-admissible?
       (periodic? : :boolean) (ema-init? : :boolean)
       (wave-idx : :fixnum) (stride : :fixnum := 8)) => :boolean
  (or periodic? (not ema-init?) (fx< wave-idx 0) (fx= (fxmodulo wave-idx (fxmax 1 stride)) 0)))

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

(def (fused-prefetch-entropy-admissible? (live-h-valid? : :boolean) (live-h-mbits : :fixnum)) => :boolean
  (or (not live-h-valid?) (fx<= live-h-mbits +prefetch-h-gate-mbits+)))

(def (shannon-predraft-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (dec.predraft-h-cap-mbits tau2-milli))

(def (effective-predraft-tau-milli (tau2-milli : :fixnum) (tau8-milli : :fixnum) (block-size : :fixnum)) => :fixnum
  (dec.effective-predraft-tau-milli tau2-milli tau8-milli block-size))

(def (prefetch-h-cap-mbits (tau2-milli : :fixnum)) => :fixnum
  (dec.prefetch-h-cap-mbits tau2-milli))

(def (prefetch-launch-admissible?
       (preempted-by-aux? : :boolean) (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum) (tau2-milli : :fixnum)) => :boolean
  (dec.prefetch-launch-admissible? preempted-by-aux? live-h-valid? live-h-mbits tau2-milli))

(def (roi-observe-admissible?
       (inram-strided? : :boolean) (verified? : :boolean) (force-unthrottled? : :boolean)) => :boolean
  (dec.roi-observe-admissible? inram-strided? verified? force-unthrottled?))

(def (horizon-saturated? (need-k : :fixnum) (cur-blk : :fixnum)) => :boolean
  (dec.horizon-saturated? need-k cur-blk))

(def (next-horizon-sat-streak (need-k : :fixnum) (cur-blk : :fixnum) (prev-streak : :fixnum)) => :fixnum
  (dec.next-horizon-sat-streak need-k cur-blk prev-streak))

(def (b1-t1-calibration-mode
       (cold? : :boolean) (sl-capable? : :boolean) (df-sl? : :boolean)
       (sl-calibrated? : :boolean) (obs-count : :fixnum)) => :symbol
  (dec.b1-t1-calibration-mode cold? sl-capable? df-sl? sl-calibrated? obs-count))

(def (inram-eblk-next-state (is-eblk? : :boolean) (consec : :fixnum))
  (if (not is-eblk?)
    (values 0 0)
    (let ((nc (fx+ (fxmax 0 consec) 1)))
      (if (fx>= nc +inram-eblk-trigger-count+)
        (values 0 +inram-eblk-pause-waves+)
        (values nc 0)))))

(def (inram-eblk-backoff-next (is-eblk? : :boolean) (consec : :fixnum) (cur-pause : :fixnum))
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
       (drained-before-acc-idx? : :boolean) (pending-stash : :fixnum) (stash-cap : :fixnum)) => :boolean
  (dec.async-stash-cap-flush-admissible?
    real-mtap? same-fifo-queue? drained-before-acc-idx? pending-stash stash-cap))

(def (inram-eblk-pause-wakeup?
       (pause-rem : :fixnum) (live-h-valid? : :boolean) (live-h-mbits : :fixnum)) => :boolean
  (and (fx> pause-rem 0) live-h-valid? (fx<= live-h-mbits +inram-eblk-wake-h-mbits+)))

(def (aux-preempt-admissible?
       (aux-n : :fixnum) (df-cap : :fixnum) (df-on? : :boolean)
       (df-pf-hit? : :boolean) (df-not-in-cd? : :boolean) (aux-cand? : :boolean)) => :boolean
  (dec.aux-preempt-dflash-admissible? aux-n df-cap df-on? df-pf-hit? df-not-in-cd? aux-cand?))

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

(def (inram-eblk-probation-wakeup-state (consec-blocks : :fixnum) (backoff-cur : :fixnum))
  (dec.inram-eblk-probation-wakeup-state consec-blocks backoff-cur))

(def (bf16-ground-max-chunk (v4-ready? : :boolean) (K : :fixnum)) => :fixnum
  (dec.bf16-ground-max-chunk v4-ready? K))

(def (inram-unprefetched-predraft-admissible?
       (prefetch-hit? : :boolean) (live-h-valid? : :boolean) (live-h-mbits : :fixnum)
       (pre-draft-skips : :fixnum) (canary-interval : :fixnum)
       (force-unthrottled? : :boolean := #f)
       (h-cap-mbits : :fixnum := +inram-unprefetched-h-gate-mbits+)) => :boolean
  (or force-unthrottled? prefetch-hit? (not live-h-valid?)
      (and (fx> canary-interval 0) (fx>= pre-draft-skips canary-interval))
      (fx<= live-h-mbits h-cap-mbits)))

(def (effective-post-chunk-window
       (oopp-enabled? : :boolean) (base-win : :fixnum) (tail-len : :fixnum := 256)) => :fixnum
  (let ((bw (fxmax 64 base-win)))
    (if oopp-enabled? (fxmin bw (fxmax 64 tail-len)) bw)))

(def (frspec-async-plan-admissible?
       (n-toks : :fixnum) (tail-n : :fixnum) (commit-barrier-depth : :fixnum)) => :boolean
  (and (fx> n-toks 0) (fx> tail-n 0) (fx= commit-barrier-depth 0)))

(def (focal-facts-async-defer-admissible? (archived-snips-count : :fixnum) (preseeded? : :boolean)) => :boolean
  (and (fx= archived-snips-count 0) preseeded?))

(def (moe-pure-b1-admissible?
       (v-n : :fixnum) (esc-active? : :boolean) (budget : :fixnum)
       (has-slot? : :boolean) (mtp-admitted? : :boolean) (has-moe? : :boolean)
       (dflash-on? : :boolean) (canary-due? : :boolean)) => :boolean
  (and (fx= v-n 1) (not esc-active?) (not canary-due?)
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

(def (ground-layer-kv-slice-bytes (max-chunk : :fixnum) (kvdim : :fixnum)) => :fixnum
  (fx* (fxmax 1 max-chunk) (fx* (fx* 2 (fxmax 1 kvdim)) 4)))

(def (ground-layer-kv-offset (layer-idx : :fixnum) (max-chunk : :fixnum) (kvdim : :fixnum)) => :fixnum
  (fx* (fxmax 0 layer-idx) (ground-layer-kv-slice-bytes max-chunk kvdim)))

(def (ground-layer-sk-slice-offset
       (layer-idx : :fixnum) (n-layers : :fixnum)
       (g : :fixnum) (n-out : :fixnum) (splits : :fixnum) (sk-partial-bytes : :fixnum)) => :fixnum
  (let* ((nl     (fxmax 1 n-layers))
         (slice  (fx* (fxmax 1 g) (fx* (fxmax 1 n-out) (fx* (fxmax 1 splits) 4))))
         (stride (fx* (fxquotient (fx+ slice 255) 256) 256)))
    (if (and (fx>= layer-idx 0) (fx< layer-idx nl) (<= (* nl stride) sk-partial-bytes))
      (fx* layer-idx stride)
      -1)))
