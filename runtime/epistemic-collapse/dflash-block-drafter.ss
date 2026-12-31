;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Parallel Single-Pass Block-Diffusion (`DFlash`) Speculative Drafter
;;; Orchestrator & Canonical Facade (`runtime/epistemic-collapse/dflash-block-drafter.ss`).
;;;
;;; Composes four cohesive sub-modules:
;;;   - `dflash-governance-policy.ss`: pure Lean-bound governance, tau-regime & admissibility laws
;;;   - `dflash-engine-state.ss`: struct definitions, buffer/PSO creation, ticket drains & rollback
;;;   - `dflash-diffusion-tapes.ss`: ground packing, cached diffusion tapes & 1-CB fused async prefetch
;;;   - `dflash-ckpt-binding.ss`: safetensors loader, FR-Spec shortlist packer & tap hook installer
;;;
;;; Strictly ZERO engine-side training, ZERO Python, ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
                 current-epistemic-collapse-think-oopp-spec)
        (only-in :tao3k/kontinuum/std/decoding/objects resolve-tau-observation-cert-rank)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/wavefront/device-program
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-cert-kind)
        (only-in "eagle-keg3-codec.ss" eagle-hidden-taps-vocab-size)
        "dflash-tree-builder.ss"
        "dflash-real-ckpt-loader.ss"
        (only-in "dflash-config-and-taps.ss"
                 dflash-prefill-ground-plan dflash-effective-chunk-tap-bounds
                 dflash-chunk-ground-plan dflash-tap-sample-fresh? dflash-effective-step-obs-ms)
        "features/jacobi-lookahead/types.ss"
        "features/jacobi-lookahead/engine.ss"
        "speculative-roi-gate.ss"
        (only-in "features/jacobi-lookahead/decode-optimality-policy.ss"
                 shannon-bpat-dflash-canary-backoff-next)
        "dflash-governance-policy.ss"
        "dflash-engine-state.ss"
        "dflash-diffusion-tapes.ss"
        "dflash-ckpt-binding.ss")

(export +dflash-max-ram-mb+ +dflash-default-block-size+
        (struct-out dflash-layer-bufs) (struct-out dflash-block-engine)
        dflash-select-entropy-gated-span dflash-build-entropy-tree!
        dflash-build-synthetic-safetensors dflash-resolve-companion-path
        dflash-engine-create dflash-engine-load-safetensors!
        dflash-engine-set-frspec-shortlist! dflash-engine-preplan-frspec-async! dflash-engine-refresh-frspec!
        dflash-engine-observe-emitted-oov!
        dflash-engine-install-tap-hook!
        dflash-engine-ground-context! dflash-engine-ground-context-span! dflash-engine-ground-context-rows!
        dflash-engine-on-prefill-chunk! dflash-engine-sync-prefill-context!
        dflash-engine-rollback-ctx! dflash-engine-veto-periodic-loop!
        dflash-engine-sample-tap-hamming-dist! dflash-tap-hamming-sample-admissible?
        dflash-engine-propose-block! dflash-engine-propose-tree! dflash-engine-commit-wave!
        dflash-engine-roi-admit? dflash-engine-roi-observe! dflash-engine-reset-roi-gate!
        dflash-renewal-reward-ms-per-tok
        dflash-warm-splitk-ctx
        dflash-warm-calibration-clean-ms
        dflash-clean-obs-update-admissible?
        dflash-clean-obs-next-ewma
        dflash-attn-regime-bucket
        dflash-tape-patch-safe?
        dflash-init-tau-b2 dflash-init-tau-b4 dflash-init-tau-b8 dflash-init-tau-b16
        dflash-effective-cert-rank
        dflash-asymmetric-tau-lane
        dflash-unified-asymmetric-tau-lane
        dflash-effective-inram-zero-ulp-tau
        dflash-prefetch-reuse-admissible?
        dflash-decoupled-wide-draft-admissible?
        dflash-decoupled-draft-block-size
        dflash-decoupled-verify-cap
        dflash-commit-should-stash-b1?
        dflash-fused-ground-diffusion-admissible?
        dflash-tap-hamming-in-flight-action
        dflash-init-tau-for-cert dflash-init-tau-for-regime
        dflash-frspec-head-size dflash-adaptive-frspec-k dflash-draft-frspec-k dflash-logits-buf-bytes dflash-effective-block-size dflash-initial-active-block-size
        dflash-horizon-realized-demand dflash-adaptive-diffusion-block-size dflash-super-wave-block-size dflash-bellman-horizon-block-size dflash-ucb-effective-tau16 dflash-robust-tau-obs-ratio lmhead-shortlist-cert-admissible?
        dflash-chunk-stale-rollback-required? dflash-prefill-sync-rollback-required? dflash-turn-horizon-preserved-block-size
        dflash-engine-sync-turn-prefill!
        dflash-shortlist-prewarm-admissible?
        dflash-plan-frspec-tail-pin!
        dflash-hybrid-tree-target-cap dflash-graft-aux-branch!
        dflash-find-primary-spine-tip dflash-extend-spine-with-aux!
        dflash-target-lmhead-shortlist-admissible?
        dflash-target-lmhead-batch-shortlist-admissible?
        dflash-oov-tail-repack-admissible?
        dflash-frspec-dynamic-head-size
        dflash-frspec-pack-slice-plan
        dflash-spine-tip-extension-admissible?
        dflash-fresh-turn-calibration-reset-required?
        dflash-kv-regime-contraction-detected?
        dflash-kv-regime-tau-damp
        dflash-engine-tau-for-width
        dflash-update-right-censored-cal-q16
        dflash-pure-verify-wave-ms dflash-topk-splitk-count
        dflash-tree-node-cold-byte-admissible?
        dflash-engine-observe-cert-tau! dflash-engine-clear-telemetry!
        dflash-fifo-pipeline-safe? dflash-async-ground-write-safe?
        dflash-tap-scatter-b-imm-offset dflash-effective-cal-scale
        dflash-hw-tau-bucket dflash-stepped-tau-for-width
        dflash-inram-unprefetched-predraft-admissible?
        dflash-fused-prefetch-entropy-admissible?
        dflash-shannon-predraft-h-cap-mbits
        dflash-effective-predraft-tau-milli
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
        dflash-engine-prefetch-hit?
        dflash-effective-post-chunk-window
        dflash-frspec-async-plan-admissible?
        focal-facts-async-defer-admissible?
        dflash-moe-pure-b1-admissible?
        dflash-b1-pre-drain-required?
        dflash-warm-prime-block-sizes
        dflash-splitk-linear-splits
        dflash-dual-qknorm-admissible?
        dflash-adaptive-max-forks
        dflash-adaptive-fork-prob-floor
        dflash-moe-aware-max-forks
        dflash-moe-aware-fork-prob-floor
        dflash-quantum-ceiling
        dflash-exact-tile-quantum-ceiling
        dflash-adaptive-quantum-ratio-bps
        dflash-adaptive-quantum-ratio-bps-v2
        dflash-quantum-fill-width
        dflash-tier-aware-quantum-fill-width
        dflash-width-aware-cal-q16-cap
        dflash-decoupled-cal-select
        dflash-update-decoupled-b2-cal-q16
        dflash-update-decoupled-frechet-cal-q16
        dflash-engine-drain-inflight-fifo!
        dflash-engine-reset! dflash-engine-stats dflash-engine->sub-ms-draft-slot
        dflash-engine-peek-frontier-anchors
        DFlashBlockDrafter.)

;; Per-chunk multi-chunk prefill grounding hook: purges stale prior-turn KV `>= chunk-c0` (`EC-1`)
;; and grounds aligned trailing prefill chunks immediately before the next chunk overwrites `tap_mh_f16`.
(def (dflash-engine-on-prefill-chunk! (eng : dflash-block-engine) (chunk-c0 : :fixnum) (chunk-cb : :fixnum) (total-pf : :fixnum)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (if (not e.has-weights?) 0
      (begin (%dflash-drain-prefetch! e) (%dflash-flush-stash! e)
        (when (dflash-chunk-stale-rollback-required? (fx+ e.base-pos (fx+ e.ctx-len e.pending-stash)) chunk-c0)
          (dflash-engine-rollback-ctx! eng chunk-c0))
        (let-values (((eff-tmin eff-tmax)
                      (dflash-effective-chunk-tap-bounds e.tap-rows-min e.tap-rows-max e.last-tap-rows)))
          (let-values (((nb _nc row-start ground-n rebased?)
                        (dflash-chunk-ground-plan e.base-pos e.ctx-len chunk-c0 chunk-cb total-pf eff-tmin eff-tmax e.block-size e.max-ctx)))
            (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)
            (if (fx<= ground-n 0) 0
              (begin
                (when rebased? (set! e.ctx-len 0) (set! e.base-pos nb) (set! e.ctx-epoch (fx+ e.ctx-epoch 1)) (set! e.ctx-rebases (fx+ e.ctx-rebases 1)))
                (when (fx> ground-n 1) (set! e.consec-blocks 0) (set! e.cooldown-rem 0) (set! e.emp-p-ewma 0.72))
                (if (dflash-engine-ground-context-rows! eng #f ground-n row-start)
                  (begin (set! e.prefill-chunk-grounded? #t) ground-n)
                  0)))))))))

;; Turn-boundary prefill coherence sync (`EC-1`, `ShannonDflashTurnCoherenceSafeSpmAndFusedDfaLaw.lean`):
;; purges stale prior-turn DFlash KV beyond `saved-toks` whenever neither multi-chunk prefill
;; nor `pre-submit-hook` already rolled back/grounded during this turn, while preserving the
;; live adaptive `SL-2` horizon (`block-size`) so blind `8 -> 16` reset never spikes `c_obs`.
(def (dflash-engine-sync-turn-prefill! (eng : dflash-block-engine) (saved-toks : :fixnum := 0)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (if (not e.has-weights?) 0
      (let* ((pos    (:- (gpu-prog-pos e.prog) :fixnum))
             (st     (fxmax 0 saved-toks))
             (cg?    e.prefill-chunk-grounded?)
             (abs-e  (fx+ e.base-pos (fx+ e.ctx-len e.pending-stash))))
        (set! e.prefill-chunk-grounded? #f)
        (if (fx<= pos 0)
          (begin (dflash-engine-reset! eng) 0)
          (begin
            (when (dflash-prefill-sync-rollback-required? cg? abs-e st)
              (dflash-engine-rollback-ctx! eng st))
            ;; Fresh-turn calibration hygiene & KV-contraction tau damping
            ;; (`CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw.lean` Section 4):
            ;; prevents a prior long-context Phase-2 turn from poisoning a fresh short turn!
            (if (dflash-fresh-turn-calibration-reset-required? st abs-e)
              (begin
                (set! e.emp-p-ewma 0.72)
                (set! e.diff-cal-q16 78643)
                (set! e.diff-cal-b2-q16 +dflash-cal-b2-q16-init+)
                (set! e.horizon-obs-waves 0)
                (set! e.horizon-sat-streak 0)
                (set! e.oov-pending-rev '())
                (set! e.oov-waves-since-repack 8)
                (when (fx> e.max-block-size 0)
                  (set! e.block-size (dflash-initial-active-block-size e.max-block-size)))
                (when (dflash-kv-regime-contraction-detected? abs-e pos)
                  (let* ((ir? (%dflash-inram-strided? e.prog))
                         (cr? (%dflash-coal-ready? e.prog)))
                    (do ((lane 0 (fx+ lane 1))) ((fx>= lane 3))
                      (let* ((d2  (dflash-kv-regime-tau-damp (f64vector-ref e.tau-b2-by-cert lane)  (dflash-init-tau-for-regime ir? cr? lane 2 #f)  abs-e pos))
                             (d4  (dflash-kv-regime-tau-damp (f64vector-ref e.tau-b4-by-cert lane)  (dflash-init-tau-for-regime ir? cr? lane 4 #f)  abs-e pos))
                             (d8  (dflash-kv-regime-tau-damp (f64vector-ref e.tau-b8-by-cert lane)  (dflash-init-tau-for-regime ir? cr? lane 8 #f)  abs-e pos))
                             (d16 (dflash-kv-regime-tau-damp (f64vector-ref e.tau-b16-by-cert lane) (dflash-init-tau-for-regime ir? cr? lane 16 #f) abs-e pos)))
                        (let-values (((m2 m4 m8 m16) (dflash-monotone-tau-quad d2 d4 d8 d16)))
                          (f64vector-set! e.tau-b2-by-cert lane m2)
                          (f64vector-set! e.tau-b4-by-cert lane m4)
                          (f64vector-set! e.tau-b8-by-cert lane m8)
                          (f64vector-set! e.tau-b16-by-cert lane m16)))))))
              (set! e.block-size (dflash-turn-horizon-preserved-block-size e.block-size e.max-block-size)))
            (dflash-engine-sync-prefill-context! eng)))))))

(def (dflash-engine-sync-prefill-context! (eng : dflash-block-engine)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (if (not e.has-weights?) 0
      (begin (%dflash-drain-prefetch! e) (%dflash-flush-stash! e)
        (let ((kvp (:- (gpu-prog-pos e.prog) :fixnum))
              (tr (if (and (fx> e.tap-rows-min 0) (fx= e.tap-rows-min e.tap-rows-max)) e.tap-rows-min (if (fx> e.tap-rows-max 0) 0 (fxmax 1 e.last-tap-rows)))))
          (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)
          (if (fx<= kvp 0) 0
            (let-values (((nb _nc row-start ground-n rebased?) (dflash-prefill-ground-plan e.base-pos e.ctx-len kvp tr e.block-size e.max-ctx)))
              (if (fx<= ground-n 0) 0
                (begin
                  (when rebased? (set! e.ctx-len 0) (set! e.base-pos nb) (set! e.ctx-epoch (fx+ e.ctx-epoch 1)) (set! e.ctx-rebases (fx+ e.ctx-rebases 1)))
                  (when (fx> ground-n 1) (set! e.consec-blocks 0) (set! e.cooldown-rem 0) (set! e.emp-p-ewma 0.72))
                  (if (dflash-engine-ground-context-rows! eng #f ground-n row-start) ground-n 0))))))))))


;; Veto periodic limit-cycle speculative amplification without `< 0.65` calibration deadlock
;; (`shannon_syntax_safe_veto_wakeup_l2_floor_and_clean_uma_sound` in Section 12).
(def (dflash-engine-veto-periodic-loop! (eng : dflash-block-engine) (target-pos : :fixnum)
                                        (had-spec-drop? : :boolean := #t)) => :void
  (using (e eng :- dflash-block-engine)
    (let ((vcd (if had-spec-drop? 4 2)))
      (when had-spec-drop?
        (set! e.loop-vetoes (fx+ e.loop-vetoes 1)))
      (set! e.veto-cooldown-rem (fxmax e.veto-cooldown-rem vcd))
      (set! e.cooldown-rem (fxmax e.cooldown-rem vcd))
      (set! e.emp-p-ewma (dflash-veto-next-emp-p e.emp-p-ewma had-spec-drop?))
      (set! e.last-prop-n 0)
      (set! e.last-prop-br 0)
      (dflash-engine-rollback-ctx! eng target-pos)))
  (void))


;; Zero-extra-wave, strided healthy-wave 64-dim centered residual phase-space recurrence observer (`ADS-DF-4b`).
(def (dflash-engine-sample-tap-hamming-dist!
       (eng : dflash-block-engine)
       (freeze-ema? : :boolean := #f)
       wave-idx: (wave-idx : :fixnum := -1)
       stride: (stride : :fixnum := 8)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (if (not (dflash-tap-hamming-sample-admissible? freeze-ema? e.tap-ema-init? wave-idx stride))
      -1
      (begin
        (let ((act (dflash-tap-hamming-in-flight-action
                     freeze-ema? (fx>= e.pending-ground-tk 0) (fx>= e.prefetch-tk 0))))
          (when (eq? act 'drain-then-read)
            (%dflash-drain-pending-ground! e))
          (let ((bid (cond ((and e.real-mtap? (fx>= e.ctx-h-bid 0)) e.ctx-h-bid) ((fx>= e.tap-hi-bid 0) e.tap-hi-bid) (else -1))))
            (if (or (eq? act 'skip)
                    (not e.has-weights?) (not e.tap-valid?) (fx< bid 0) (fx< e.H 64)
                    (fx>= e.pending-ground-tk 0) (fx>= e.prefetch-tk 0)
                    (not (dflash-tap-sample-fresh? e.tap-write-epoch e.tap-sampled-epoch)))
              -1
              (let ((d (begin (set! e.tap-sampled-epoch e.tap-write-epoch)
                              (dflash-sample-tap-hamming-64! e.prog bid e.tap-cur64 e.tap-ema64 e.tap-prev-sign64 e.tap-ema-init? freeze-ema?))))
                (unless e.tap-ema-init? (set! e.tap-ema-init? #t))
                d))))))))


(def (dflash-engine-propose-block! (eng : dflash-block-engine) (anchor-tok : :fixnum) (out-toks : :s32vector) (max-j : :fixnum) (force-unthrottled? : :boolean := #f)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (%dflash-flush-stash! e)
    (if (or (not e.has-weights?) (fx<= max-j 0) (fx> (+ e.ctx-len e.block-size) e.max-ctx)) 0
      (let ((dt-ms (%dflash-run-block-diffusion! e anchor-tok)))
        (if (fl< dt-ms 0.0) 0
          (let ((ns (fx- e.block-size 1)))
            (do ((s 0 (fx+ s 1))) ((fx>= s ns)) (f32vector-set! e.host-probs s (f32vector-ref e.host-meta (fx* (fx+ s 1) 4))))
            (let-values (((k-star el)
                          (if force-unthrottled? (values (fxmin ns max-j) (exact->inexact (fx+ 1 (fxmin ns max-j))))
                            (dflash-select-entropy-gated-span e.host-probs ns max-j dt-ms (entropy-tree-governor-t1-ms-ewma e.governor) (lambda (B) (entropy-governor-tau-for-width e.governor B)) 0.03 e.max-obs-frac))))
              (set! e.last-el el)
              (if (fx<= k-star 0) (begin (set! e.entropy-blocked (fx+ e.entropy-blocked 1)) 0)
                (begin (do ((s 0 (fx+ s 1))) ((fx>= s k-star)) (s32vector-set! out-toks s (u32vector-ref e.host-toks (fx* (fx+ s 1) 2))))
                       (set! e.total-proposed (fx+ e.total-proposed k-star)) k-star)))))))))

(def (%dflash-active-cert-rank prog) => :fixnum
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (if (not (pre-wired-expert-slab-driver? pdrv))
      -1
      (case (pre-wired-expert-slab-driver-cert-kind pdrv)
        ((bounded-kl) 0)
        ((argmax-invariant) 1)
        (else 2)))))

(def (%dflash-sync-tau-regime! (e : dflash-block-engine) (ir? : :boolean) (cr? : :boolean)) => :void
  (cond
    ((and ir? cr? (not e.tau-coal-regime?))
     (set! e.tau-inram-regime? #t)
     (set! e.tau-coal-regime? #t)
     (set! e.tau16-obs-mask 0)
     (do ((lane 0 (fx+ lane 1))) ((fx>= lane 3))
       (f64vector-set! e.tau-b2-by-cert lane (dflash-init-tau-for-regime #t #t lane 2 #f))
       (f64vector-set! e.tau-b4-by-cert lane (dflash-init-tau-for-regime #t #t lane 4 #f))
       (f64vector-set! e.tau-b8-by-cert lane (dflash-init-tau-for-regime #t #t lane 8 #f))
       (f64vector-set! e.tau-b16-by-cert lane (dflash-init-tau-for-regime #t #t lane 16 #f))))
    ((and (not ir?) e.tau-coal-regime?)
     (set! e.tau-inram-regime? #f)
     (set! e.tau-coal-regime? #f)
     (set! e.tau16-obs-mask 0)
     (do ((lane 0 (fx+ lane 1))) ((fx>= lane 3))
       (f64vector-set! e.tau-b2-by-cert lane (dflash-init-tau-for-regime #f #f lane 2 #f))
       (f64vector-set! e.tau-b4-by-cert lane (dflash-init-tau-for-regime #f #f lane 4 #f))
       (f64vector-set! e.tau-b8-by-cert lane (dflash-init-tau-for-regime #f #f lane 8 #f))
       (f64vector-set! e.tau-b16-by-cert lane (dflash-init-tau-for-regime #f #f lane 16 #f)))))
  (void))

(def (%dflash-tau16-calibrated? (e : dflash-block-engine) (rk : :fixnum)
                                (ir? : :boolean) (cr? : :boolean)) => :boolean
  (let ((bit (if (fx< rk 0)
               8
               (let* ((eff (dflash-unified-asymmetric-tau-lane ir? cr? rk))
                      (idx (cond ((fx<= eff 0) 0) ((fx= eff 1) 1) (else 2))))
                 (fxarithmetic-shift-left 1 idx)))))
    (not (fx= (fxand e.tau16-obs-mask bit) 0))))

(def (%dflash-tau-for-width (e : dflash-block-engine) (B : :fixnum)) => :flonum
  (let ((rk (%dflash-active-cert-rank e.prog)))
    (if (fx< rk 0)
      (let* ((t2  (entropy-governor-tau-for-width e.governor 2))
             (t4  (entropy-governor-tau-for-width e.governor 4))
             (t8  (entropy-governor-tau-for-width e.governor 8))
             (t16 (dflash-ucb-effective-tau16
                    t8 (entropy-governor-tau-for-width e.governor 16)
                    e.block-size (%dflash-tau16-calibrated? e rk #t #f))))
        (dflash-stepped-tau-for-width B t2 t4 t8 t16))
      (let* ((ir? (%dflash-inram-strided? e.prog))
             (cr? (%dflash-coal-ready? e.prog))
             (_   (%dflash-sync-tau-regime! e ir? cr?))
             (eff (dflash-unified-asymmetric-tau-lane ir? cr? rk)))
        (let* ((sel (lambda ((v : :f64vector) (wb : :fixnum)) => :flonum
                      (if (fx>= eff 2)
                        (dflash-effective-inram-zero-ulp-tau
                          ir? cr? e.lane2-obs wb
                          (dflash-cert-stratified-tau-select v 0)
                          (dflash-cert-stratified-tau-select v 2))
                        (dflash-cert-stratified-tau-select v eff))))
               (t8  (sel e.tau-b8-by-cert 8))
               (t16 (dflash-ucb-effective-tau16
                      t8 (sel e.tau-b16-by-cert 16)
                      e.block-size (%dflash-tau16-calibrated? e rk ir? cr?))))
          (dflash-stepped-tau-for-width
            B
            (sel e.tau-b2-by-cert 2)
            (sel e.tau-b4-by-cert 4)
            t8
            t16))))))

(def (dflash-engine-tau-for-width (eng : dflash-block-engine) (B : :fixnum)) => :flonum
  (using (e eng :- dflash-block-engine)
    (%dflash-tau-for-width e B)))

(def (dflash-engine-observe-cert-tau! (eng : dflash-block-engine) (B : :fixnum)
                                      (wave-ms : :flonum) (t1-ms : :flonum)
                                      (cold-tape? : :boolean)
                                      (exec-cert-rank-opt : :fixnum := -1)
                                      (transient-miss-burst? : :boolean := #f)) => :void
  (using (e eng :- dflash-block-engine)
    (when (and (not cold-tape?) (not transient-miss-burst?) (fx>= B 2) (fl> wave-ms 0.0) (fl> t1-ms 0.5))
      (let ((rk (resolve-tau-observation-cert-rank
                  exec-cert-rank-opt
                  (%dflash-active-cert-rank e.prog))))
        (if (fx< rk 0)
          (when (fx>= B 9)
            (when (fx= (fxand e.tau16-obs-mask 8) 0)
              (let* ((r0 (fl/ wave-ms (flmax 1.0 t1-ms)))
                     (r  (flmax (entropy-tree-governor-tau-b8 e.governor) (flmax 1.0 (flmin 6.0 r0)))))
                (set! (entropy-tree-governor-tau-b16 e.governor) r)))
            (set! e.tau16-obs-mask (fxior e.tau16-obs-mask 8)))
          (let* ((ir? (%dflash-inram-strided? e.prog))
                 (cr? (%dflash-coal-ready? e.prog))
                 (_   (%dflash-sync-tau-regime! e ir? cr?))
                 (eff (dflash-unified-asymmetric-tau-lane ir? cr? rk))
                 (idx (cond ((fx<= eff 0) 0) ((fx= eff 1) 1) (else 2)))
                 (r0  (fl/ wave-ms (flmax 1.0 t1-ms)))
                 (bk  (dflash-hw-tau-bucket B))
                 (tv  (case bk
                        ((2)  e.tau-b2-by-cert)
                        ((4)  e.tau-b4-by-cert)
                        ((8)  e.tau-b8-by-cert)
                        (else e.tau-b16-by-cert)))
                 (b16-bit (fxarithmetic-shift-left 1 idx))
                 (first16? (and (fx= bk 16) (fx= (fxand e.tau16-obs-mask b16-bit) 0)))
                 (r   (if first16?
                        (flmax 1.0 (flmin 6.0 r0))
                        (dflash-robust-tau-obs-ratio (f64vector-ref tv idx) r0))))
            (if first16?
              (begin
                (f64vector-set! e.tau-b16-by-cert idx r)
                (set! e.tau16-obs-mask (fxior e.tau16-obs-mask b16-bit)))
              (dflash-cert-stratified-tau-update! tv eff r))
            (when (fx>= eff 2)
              (set! e.lane2-obs (fx+ e.lane2-obs 1)))
            (let-values (((m2 m4 m8 m16)
                          (dflash-monotone-tau-quad
                            (f64vector-ref e.tau-b2-by-cert idx)
                            (f64vector-ref e.tau-b4-by-cert idx)
                            (f64vector-ref e.tau-b8-by-cert idx)
                            (f64vector-ref e.tau-b16-by-cert idx))))
              (f64vector-set! e.tau-b2-by-cert idx m2)
              (f64vector-set! e.tau-b4-by-cert idx m4)
              (f64vector-set! e.tau-b8-by-cert idx m8)
              (f64vector-set! e.tau-b16-by-cert idx m16)))))))
  (void))


;; Unified POO-parameterized zero-regret online DFlash Renewal-Reward ROI gate
;; (`UnifiedSpeculativeRoiGateSafety` + Jensen's Inequality Refutation):
;; demand-driven admission + unbiased `E[T]/E[N]` accounting + Shannon entropy-drop
;; phase-transition wakeup + 1-wave probation fluke rejection.
(def (dflash-engine-reset-roi-gate! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (speculative-roi-gate-reset! e.roi-gate)
    (set! e.roi-backoff-h-mbits 0)
    (when (fx= e.veto-cooldown-rem 0)
      (set! e.cooldown-rem 0)
      (set! e.consec-blocks 0)
      (set! e.eblk-backoff-cur 0)
      (set! e.backoff-h-mbits 0)
      (set! e.pre-draft-skips 0)))
  (void))

(def (dflash-engine-roi-admit? (eng : dflash-block-engine)) => :boolean
  (using (e eng :- dflash-block-engine)
    (when (speculative-roi-gate-in-cooldown? e.roi-gate)
      (let* ((ir?    (%dflash-inram-strided? e.prog))
             (lh-ok? (entropy-tree-governor-live-h-valid? e.governor))
             (lh-mb  (if lh-ok? (inexact->exact (round (fl* (entropy-tree-governor-live-h-ewma e.governor) 1000.0))) 0)))
        (when (dflash-entropy-drop-wakeup? ir? e.veto-cooldown-rem (speculative-roi-gate-skip-rem e.roi-gate) lh-ok? lh-mb e.roi-backoff-h-mbits)
          (speculative-roi-gate-arm-canary! e.roi-gate)
          (set! e.roi-backoff-h-mbits 0))))
    (speculative-roi-gate-admit? e.roi-gate #t)))

(def (dflash-engine-roi-observe!
       (eng : dflash-block-engine)
       (admitted? : :boolean)
       (n-acc : :fixnum)
       (draft-ms : :flonum)
       (verify-ms : :flonum)
       (extra-ms : :flonum)
       (cold-tape? : :boolean := #f)
       (proposed-width : :fixnum := 4)
       (transient-miss-burst? : :boolean := #f)) => :void
  (using (e eng :- dflash-block-engine)
    (let ((t1-ms (entropy-tree-governor-t1-ms-ewma e.governor)))
      (when (fl> t1-ms 1.0)
        (let* ((was-cd? (speculative-roi-gate-in-cooldown? e.roi-gate))
               (eff-b1  (dflash-symmetric-roi-base-b1-ms
                          (%dflash-inram-strided? e.prog) t1-ms e.clean-ground-ms-ewma)))
          (speculative-roi-gate-observe!
            e.roi-gate admitted? n-acc draft-ms verify-ms extra-ms eff-b1
            (or cold-tape? transient-miss-burst?) #t proposed-width transient-miss-burst?)
          (when (and (not was-cd?) (speculative-roi-gate-in-cooldown? e.roi-gate))
            (set! e.roi-backoff-h-mbits
              (if (entropy-tree-governor-live-h-valid? e.governor)
                (inexact->exact (round (fl* (entropy-tree-governor-live-h-ewma e.governor) 1000.0)))
                0)))))))
  (void))

;; Pure read-only live prefetch-hit query (zero mutation, zero cooldown burn).
(def (dflash-engine-prefetch-hit? (eng : dflash-block-engine) (anchor-tok : :fixnum)) => :boolean
  (using (e eng :- dflash-block-engine)
    (and e.has-weights?
         (dflash-prefetch-reuse-admissible?
           e.prefetch-valid? e.prefetch-anchor e.prefetch-epoch e.prefetch-tk
           anchor-tok e.ctx-epoch e.pending-stash (fx> e.veto-cooldown-rem 0) #f
           e.prefetch-bd e.block-size))))

(def (dflash-engine-propose-tree! (eng : dflash-block-engine) (anchor-tok : :fixnum) (out-toks : :s32vector) (out-pars : :s32vector) (cap : :fixnum) (allow-branch? : :boolean := #t) (force-unthrottled? : :boolean := #f))
  (using (e eng :- dflash-block-engine)
    (set! e.last-obs-ms (dflash-effective-step-obs-ms #f 0.0))
    (set! e.last-flush-ms 0.0)
    (if (or (not e.has-weights?) (fx<= cap 1) (fx> (+ e.ctx-len e.pending-stash e.block-size) e.max-ctx)) (values 1 0 1.0)
      (let* ((ir?    (%dflash-inram-strided? e.prog))
             (lh-ok? (entropy-tree-governor-live-h-valid? e.governor))
             (lh-mb  (if lh-ok? (inexact->exact (round (fl* (entropy-tree-governor-live-h-ewma e.governor) 1000.0))) 0)))
        (when (and (not force-unthrottled?)
                   (or (dflash-entropy-drop-wakeup? ir? e.veto-cooldown-rem e.cooldown-rem lh-ok? lh-mb e.backoff-h-mbits)
                       (and ir? (fx= e.veto-cooldown-rem 0)
                            (dflash-inram-eblk-probation-wakeup? e.cooldown-rem e.eblk-backoff-cur lh-ok? lh-mb))))
          (let-values (((np nc nb) (dflash-inram-eblk-probation-wakeup-state e.consec-blocks e.eblk-backoff-cur)))
            (set! e.cooldown-rem np)
            (set! e.backoff-h-mbits 0)
            (set! e.consec-blocks nc)
            (set! e.eblk-backoff-cur nb)))
        ;; Single-authority governor + bounded In-RAM `eblk` short pause (`<= 3` waves) &
        ;; monotone tau(2)-aware pre-draft Shannon cap (`Q6kBk128SingleReadAndEntropyGatedPrefetchSafety.lean`):
        (let* ((canary (if ir? 4 8))
               (pf-hit? (dflash-prefetch-reuse-admissible?
                          e.prefetch-valid? e.prefetch-anchor e.prefetch-epoch e.prefetch-tk
                          anchor-tok e.ctx-epoch e.pending-stash (fx> e.veto-cooldown-rem 0) #f
                          e.prefetch-bd e.block-size))
               (tau2-m  (inexact->exact (round (fl* (%dflash-tau-for-width e 2) 1000.0))))
               (tau8-m  (inexact->exact (round (fl* (%dflash-tau-for-width e 8) 1000.0))))
               (tau-eff (dflash-effective-predraft-tau-milli tau2-m tau8-m e.block-size))
               (h-cap   (dflash-shannon-predraft-h-cap-mbits tau-eff))
               (overram-pre-ok?
                 (or ir?
                     (shannon-dflash-adaptive-pre-draft-admissible? #f lh-ok? lh-mb e.pre-draft-skips canary force-unthrottled?)))
               (inram-pre-ok?
                 (or (not ir?)
                     (and (or force-unthrottled? (fx= e.cooldown-rem 0))
                          (dflash-inram-unprefetched-predraft-admissible?
                            pf-hit? lh-ok? lh-mb e.pre-draft-skips canary force-unthrottled? h-cap))))
               (adm? (and inram-pre-ok?
                          (dflash-single-authority-admissible? ir? force-unthrottled? #t e.veto-cooldown-rem e.cooldown-rem overram-pre-ok?))))
          (if (not adm?)
            (begin
              (when (fx> e.veto-cooldown-rem 0)
                (set! e.veto-cooldown-rem (fx- e.veto-cooldown-rem 1)))
              (when (fx> e.cooldown-rem 0)
                (set! e.cooldown-rem (fx- e.cooldown-rem 1)))
              (when (and (fx= e.veto-cooldown-rem 0) (fx= e.cooldown-rem 0)
                         (or (and (not ir?) (not overram-pre-ok?))
                             (and ir? (not inram-pre-ok?))))
                (set! e.pre-draft-skips (fx+ e.pre-draft-skips 1)))
              (values 1 0 1.0))
            (begin
              (set! e.pre-draft-skips 0)
              (let ((tf0 (%now-ms)))
                ;; Serial FIFO queue pipelining (`dflashFifoPipelineSafe`):
                ;; submit stash-flush asynchronously right before the waited block-diffusion CB!
                (%dflash-flush-stash! e async?: #t)
                (set! e.last-flush-ms (flmax 0.0 (fl- (%now-ms) tf0))))
              (let ((dt-ms (%dflash-run-block-diffusion! e anchor-tok)))
                (if (fl< dt-ms 0.0) (values 1 0 1.0)
                  (let* ((_obs (set! e.last-obs-ms (dflash-effective-step-obs-ms #t dt-ms)))
                         (em-m (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 e.emp-p-ewma)) 1000.0))))
                         (cal (dflash-effective-cal-scale em-m e.total-blocks))
                         (cold-fn (if (or force-unthrottled? ir?)
                                    #f
                                    (lambda (depth is-fork? prob)
                                      (dflash-tree-node-cold-byte-admissible? #f depth is-fork? prob)))))
                    (set! e.last-p1-prob (flmax 0.0 (flmin 1.0 (f32vector-ref e.host-meta 4))))
                    (let-values (((vn br el)
                                  (dflash-build-entropy-tree! anchor-tok e.host-toks e.host-meta e.block-size out-toks out-pars cap dt-ms
                                    (entropy-tree-governor-t1-ms-ewma e.governor) (lambda (B) (%dflash-tau-for-width e B))
                                    allow-branch? force-unthrottled? 0.02 e.max-obs-frac cal e.diff-cal-q16 cold-fn #t e.tree-scratch e.emp-p-ewma e.diff-cal-b2-q16
                                    (and (pre-wired-expert-slab-driver-for-prog e.prog) #t))))
                      (set! e.last-el el)
                      (if (fx<= vn 1)
                        ;; Single-Authority Governance (`SingleAuthorityEblkUnionCapAndHorizonSaturationLaw.lean`):
                        ;; NEVER decay `emp-p-ewma` on unverified blocked waves; on In-RAM Strided,
                        ;; `eblk` is governed solely by bounded `dflash-inram-eblk-next-state` (never
                        ;; double-charging outer `SpeculativeRoiGate` or poisoning 4-wave canary probes),
                        ;; while Over-RAM keeps outer ROI cold-DMA protection active.
                        (let ((b-cd (if ir? 4 8))
                              (m-cd (dflash-canary-cooldown-cap ir?)))
                          (set! e.last-wave-eblk? #t)
                          (set! e.emp-p-ewma (dflash-next-emp-p-ewma e.emp-p-ewma #f 0.0))
                          (set! e.entropy-blocked (fx+ e.entropy-blocked 1))
                          (when (dflash-roi-observe-admissible? ir? #f force-unthrottled?)
                            (dflash-engine-roi-observe! eng #f 1 dt-ms 0.0 0.0 #f))
                          (if ir?
                            (let-values (((nc np ncur) (dflash-inram-eblk-backoff-next #t e.consec-blocks e.eblk-backoff-cur)))
                              (set! e.consec-blocks nc)
                              (set! e.eblk-backoff-cur ncur)
                              (when (fx> np 0)
                                (set! e.cooldown-rem np)
                                (set! e.backoff-h-mbits (if lh-ok? lh-mb 0))))
                            (let-values (((nc ncd) (shannon-bpat-dflash-canary-backoff-next #t e.consec-blocks 3 b-cd m-cd)))
                              (set! e.consec-blocks nc)
                              (when (fx> ncd 0)
                                (set! e.cooldown-rem (fxmax e.cooldown-rem ncd))
                                (set! e.backoff-h-mbits (if lh-ok? lh-mb 0)))))
                          (values 1 0 1.0))
                        (let-values (((nc _ncd ncur)
                                      (if ir?
                                        (dflash-inram-eblk-backoff-next #f e.consec-blocks e.eblk-backoff-cur)
                                        (let-values (((c2 d2) (shannon-bpat-dflash-canary-backoff-next #f e.consec-blocks 3 (if ir? 4 8) (dflash-canary-cooldown-cap ir?))))
                                          (values c2 d2 0)))))
                          (set! e.last-wave-eblk? #f)
                          (set! e.consec-blocks nc)
                          (set! e.eblk-backoff-cur ncur)
                          (set! e.last-prop-n vn)
                          (set! e.last-prop-br br)
                          (set! e.total-proposed (fx+ e.total-proposed (fx- vn 1)))
                          (set! e.total-tree-forks (fx+ e.total-tree-forks br)) (values vn br el))))))))))))))

(def (dflash-engine-commit-wave! (eng : dflash-block-engine) (n-acc : :fixnum)
                                 (acc-nodes #f) (next-anchor : :fixnum := -1)
                                 (preempted-by-aux? : :boolean := #f)
                                 (max-verify-cap : :fixnum := 0)) => :void
  (using (e eng :- dflash-block-engine)
    (when (and e.has-weights? (fx> n-acc 0))
      (when (fx> e.last-prop-n 1)
        (let* ((prop-n   e.last-prop-n)
               (sc       e.tree-scratch)
               (raw-cn   (if (dflash-tree-scratch? sc) (dflash-tree-scratch-last-core-n sc) prop-n))
               (core-n   (if (and (fx>= raw-cn 2) (fx<= raw-cn prop-n)) raw-cn prop-n))
               (core-br  (if (and (dflash-tree-scratch? sc) (fx< core-n prop-n))
                           (dflash-tree-scratch-last-core-br sc)
                           e.last-prop-br))
               (core-el  (if (and (dflash-tree-scratch? sc) (fx< core-n prop-n))
                           (dflash-tree-scratch-last-core-el sc)
                           e.last-el))
               (core-sw  (dflash-tree-spine-capacity core-n core-br))
               (core-acc (fxmin n-acc core-sw))
               (obs      (dflash-right-censored-emp-p core-acc core-sw))
               (need-k   (dflash-horizon-realized-demand n-acc prop-n))
               (nobs     (fx+ e.horizon-obs-waves 1))
               (nsat     (dflash-next-horizon-sat-streak need-k e.block-size e.horizon-sat-streak))
               (next-p   (dflash-next-emp-p-ewma e.emp-p-ewma #t obs))
               (t1-ms    (flmax 1.0 (entropy-tree-governor-t1-ms-ewma e.governor)))
               (c-d      (fl/ (fl+ (flmax 0.0 e.clean-diff-ms-ewma) (flmax 0.0 e.clean-ground-ms-ewma)) t1-ms))
               (t16-bit  (let ((rk (%dflash-active-cert-rank e.prog)))
                           (if (fx< rk 0)
                             8
                             (let* ((ir? (%dflash-inram-strided? e.prog))
                                    (cr? (%dflash-coal-ready? e.prog))
                                    (eff (dflash-unified-asymmetric-tau-lane ir? cr? rk))
                                    (idx (cond ((fx<= eff 0) 0) ((fx= eff 1) 1) (else 2))))
                               (fxarithmetic-shift-left 1 idx)))))
               (t16-cal? (not (fx= (fxand e.tau16-obs-mask t16-bit) 0)))
               (nblk     (dflash-bellman-horizon-block-size
                           e.max-block-size e.block-size need-k nobs nsat
                           next-p (%dflash-tau-for-width e 8) (%dflash-tau-for-width e 16)
                           c-d max-verify-cap t16-cal?)))
          (set! e.emp-p-ewma next-p)
          (set! e.diff-cal-b2-q16 (dflash-update-decoupled-b2-cal-q16 e.diff-cal-b2-q16 core-acc (fl+ 1.0 e.last-p1-prob) core-sw))
          (set! e.diff-cal-q16 (dflash-update-decoupled-frechet-cal-q16 e.diff-cal-q16 core-acc core-el core-sw))
          (set! e.horizon-obs-waves nobs)
          (set! e.horizon-sat-streak (if (fx= nblk e.block-size) nsat 0))
          (unless (fx= nblk e.block-size)
            (%dflash-drain-prefetch! e)
            (set! e.block-size nblk))
          (set! e.last-prop-n 0)
          (set! e.last-prop-br 0)))
      ;; 1-CB Fused Async Ground + Block-Diffusion Prefetch (`UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw.lean`):
      ;; Suppresses redundant GPU diffusion prefetch on aux-preempted (`suffix`/`trace-jit`/`ec`) waves
      ;; and aligns commit-time entropy ceiling strictly with `min(1950, predraft-h-cap(tau2))`.
      (let* ((was-eblk? e.last-wave-eblk?)
             (lh-ok?    (entropy-tree-governor-live-h-valid? e.governor))
             (lh-mb     (if lh-ok? (inexact->exact (round (fl* (entropy-tree-governor-live-h-ewma e.governor) 1000.0))) 0))
             (tau2-m    (inexact->exact (round (fl* (%dflash-tau-for-width e 2) 1000.0))))
             (tau8-m    (inexact->exact (round (fl* (%dflash-tau-for-width e 8) 1000.0))))
             (tau-eff   (dflash-effective-predraft-tau-milli tau2-m tau8-m e.block-size))
             (pf-h-ok?  (dflash-prefetch-launch-admissible? preempted-by-aux? lh-ok? lh-mb tau-eff)))
        (set! e.last-wave-eblk? #f)
      (cond
        ((and (fl> e.clean-diff-ms-ewma 0.01)
              (fx= e.cooldown-rem 0)
              pf-h-ok?
              (dflash-fused-ground-diffusion-admissible?
                e.has-weights? e.real-mtap? n-acc +dflash-ground-chunk-rows+
                next-anchor e.pending-stash e.veto-cooldown-rem
                (speculative-roi-gate-in-cooldown? e.roi-gate)
                e.ctx-len e.block-size e.max-ctx was-eblk? preempted-by-aux?))
         (%dflash-submit-fused-ground-and-prefetch! e n-acc acc-nodes next-anchor))
        ((and e.real-mtap?
              (or (not acc-nodes) (and (s32vector? acc-nodes) (fx= (s32vector-ref acc-nodes 0) 0)))
              (dflash-commit-should-stash-b1?
                n-acc next-anchor
                (speculative-roi-gate-in-cooldown? e.roi-gate)
                e.cooldown-rem e.veto-cooldown-rem
                (fx< (fx+ e.ctx-len (fx+ e.pending-stash e.block-size)) e.max-ctx)
                (fl> e.clean-diff-ms-ewma 0.01)
                (or was-eblk? (not pf-h-ok?))))
         (%dflash-drain-prefetch! e)
         (when (dflash-stash-b1-tap-async! e.prog e.tap-mh-f16-bid (fx* e.fc-in-mult e.H) +dflash-stash-base+ e.pending-stash e.tape-u8)
           (set! e.pending-stash (fx+ e.pending-stash 1)) (set! e.tap-valid? #t)
           (when (fx>= e.pending-stash +dflash-stash-cap+)
             (if (dflash-async-stash-cap-flush-admissible? e.real-mtap? #t #t e.pending-stash +dflash-stash-cap+)
               (%dflash-flush-stash! e async?: #t)
               (%dflash-flush-stash! e)))))
        (e.real-mtap?
         (%dflash-flush-stash! e async?: #t)
         (dflash-engine-ground-context-rows! e acc-nodes n-acc 0 wait?: #f)
         (when (and (fx>= next-anchor 0) pf-h-ok? (fx= e.cooldown-rem 0))
           (%dflash-launch-prefetch-async! e next-anchor)))
        (else (dflash-engine-ground-context-span! e 0 n-acc)))))) (void))

;; `SQ-4`: Drain any in-flight async DFlash FIFO CB strictly before sampling `t-b1-0`
;; on `direct-b1` so stale prefetch/ground latency never inflates `t1-ms-ewma`.
(def (dflash-engine-drain-inflight-fifo! (eng : dflash-block-engine)) => :boolean
  (using (e eng :- dflash-block-engine)
    (let ((pf-live? (and e.prefetch-valid? (fx>= e.prefetch-tk 0)))
          (gr-live? (fx>= e.pending-ground-tk 0)))
      (if (dflash-b1-pre-drain-required? #t pf-live? gr-live?)
        (begin
          (when pf-live? (%dflash-drain-prefetch! e))
          (when (fx>= e.pending-ground-tk 0) (%dflash-drain-pending-ground! e))
          #t)
        #f))))

(def (dflash-engine-reset! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (%dflash-drain-pending-ground! e)
    (set! e.base-pos 0) (set! e.ctx-len 0) (set! e.pending-stash 0) (set! e.ctx-epoch (fx+ e.ctx-epoch 1))
    (set! e.tap-valid? #f) (set! e.tap-ema-init? #f) (set! e.last-tap-rows 0) (set! e.tap-rows-min 0) (set! e.tap-rows-max 0)
    (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1) (set! e.tap-sampled-epoch e.tap-write-epoch)
    (set! e.cooldown-rem 0) (set! e.veto-cooldown-rem 0) (set! e.backoff-h-mbits 0) (set! e.consec-blocks 0) (set! e.eblk-backoff-cur 0) (set! e.pre-draft-skips 0) (set! e.last-prop-n 0) (set! e.last-prop-br 0) (set! e.emp-p-ewma 0.72) (set! e.diff-cal-q16 78643) (set! e.diff-cal-b2-q16 +dflash-cal-b2-q16-init+) (set! e.last-p1-prob 0.5)
    ;; Preserve hardware-calibrated `tau-b{2,4,8}-by-cert` across turn resets whenever the
    ;; residency regime (`inram-strided?`) is unchanged (`dflash_inram_cert_invariant_tau_and_reset_persistence_sound`).
    (let ((ir? (%dflash-inram-strided? e.prog)))
      (unless (eq? ir? e.tau-inram-regime?)
        (set! e.tau-inram-regime? ir?)
        (set! e.tau16-obs-mask 0)
        (set! e.lane2-obs 0)
        (do ((k 0 (fx+ k 1))) ((fx>= k 3))
          (f64vector-set! e.tau-b2-by-cert k (dflash-init-tau-for-cert ir? k 2))
          (f64vector-set! e.tau-b4-by-cert k (dflash-init-tau-for-cert ir? k 4))
          (f64vector-set! e.tau-b8-by-cert k (dflash-init-tau-for-cert ir? k 8))
          (f64vector-set! e.tau-b16-by-cert k (dflash-init-tau-for-cert ir? k 16)))))
    (set! e.last-flush-ms 0.0) (set! e.last-obs-ms 0.0)
    (speculative-roi-gate-reset! e.roi-gate)
    (set! e.roi-backoff-h-mbits 0)
    (set! e.last-wave-eblk? #f)
    (set! e.horizon-obs-waves 0)
    (set! e.horizon-sat-streak 0)
    (set! e.prefill-chunk-grounded? #f)
    (set! e.oov-pending-rev '())
    (set! e.oov-waves-since-repack 8)
    (when (fx> e.max-block-size 0)
      (set! e.block-size (dflash-initial-active-block-size e.max-block-size)))) (void))
;; Read-only zero-allocation Shannon next-wave bonus anchor extractor (`PO-4`):
;; extracts `F_next(V) = {top1(eff-vc)} U {top2(r) | 1 <= r < min(4, eff-vc)}`
;; from immutable `e.host-toks` while the exclusive target Metal verify ticket
;; runs, returning a list of `(vector anchor-tok prev1 prev2)` specs for
;; Chase-Lev `WSDeque` frontier pre-hydration.
(def (dflash-engine-peek-frontier-anchors (eng : dflash-block-engine)
                                          (v-toks : :s32vector)
                                          (v-pars : :s32vector)
                                          (eff-vc : :fixnum)
                                          (prev1-root : :fixnum)
                                          (prev2-root : :fixnum)) => :list
  (using (e eng :- dflash-block-engine)
    (let* ((bd   e.block-size)
           (ht   e.host-toks)
           (hlen (if (u32vector? ht) (u32vector-length ht) 0))
           (vlim (fxmin eff-vc (fxmin (s32vector-length v-toks) (s32vector-length v-pars))))
           (acc  '())
           (seen '()))
      (when (and e.has-weights? (fx> bd 1) (fx>= hlen (fx* bd 2)) (fx> vlim 0))
        ;; 1. Full-accept bonus continuation anchor: `top1(eff-vc)` when `eff-vc < bd`.
        (when (and (fx> eff-vc 0) (fx< eff-vc bd))
          (let ((t-full (u32vector-ref ht (fx* eff-vc 2))))
            (when (and (fx>= t-full 0) (not (memv t-full seen)))
              (let* ((p1 (s32vector-ref v-toks (fx- vlim 1)))
                     (pp (s32vector-ref v-pars (fx- vlim 1)))
                     (p2 (if (and (fx>= pp 0) (fx< pp vlim)) (s32vector-ref v-toks pp) prev1-root)))
                (set! seen (cons t-full seen))
                (set! acc (cons (vector t-full p1 p2) acc))))))
        ;; 2. Early-rejection bonus alternatives: `top2(r)` for `r = 1 .. min(3, eff-vc-1)`.
        (let ((rmax (fxmin 4 (fxmin bd vlim))))
          (do ((r 1 (fx+ r 1))) ((fx>= r rmax))
            (let ((t2 (u32vector-ref ht (fx+ (fx* r 2) 1))))
              (when (and (fx>= t2 0) (not (memv t2 seen)))
                (let* ((par (s32vector-ref v-pars r))
                       (p1  (if (and (fx>= par 0) (fx< par vlim)) (s32vector-ref v-toks par) prev1-root))
                       (pp  (if (and (fx> par 0) (fx< par vlim)) (s32vector-ref v-pars par) -1))
                       (p2  (if (and (fx>= pp 0) (fx< pp vlim)) (s32vector-ref v-toks pp) prev2-root)))
                  (set! seen (cons t2 seen))
                  (set! acc (cons (vector t2 p1 p2) acc))))))))
      (reverse acc))))

(def (dflash-engine-stats (eng : dflash-block-engine)) => :list
  (using (e eng :- dflash-block-engine)
    `((has-weights? . ,e.has-weights?) (real-mtap? . ,e.real-mtap?) (packed-q4gpu? . ,e.packed-q4gpu?)
      (fr-q4gpu? . ,(fx>= e.fr-q4gpu-bid 0)) (k-fr . ,e.K-fr) (k-fr-draft . ,e.K-fr-draft) (use-full-vocab? . ,e.use-full-vocab?)
      (fc-in-mult . ,e.fc-in-mult) (block-size . ,e.block-size) (head-dim . ,e.hd) (n-layers . ,e.n-layers) (ram-mb . ,e.ram-mb)
      (base-pos . ,e.base-pos) (ctx-len . ,e.ctx-len) (pending-stash . ,e.pending-stash) (ctx-epoch . ,e.ctx-epoch)
      (ctx-rebases . ,e.ctx-rebases) (loop-vetoes . ,e.loop-vetoes) (total-blocks . ,e.total-blocks) (total-proposed . ,e.total-proposed)
      (prefetch-hits . ,e.prefetch-hits) (prefetch-discards . ,e.prefetch-discards)
      (total-tree-forks . ,e.total-tree-forks) (entropy-blocked . ,e.entropy-blocked) (roi-skips . ,(speculative-roi-gate-roi-skips e.roi-gate))
      (last-draft-ms . ,e.last-draft-ms) (last-flush-ms . ,e.last-flush-ms) (last-el . ,e.last-el)
      (emp-p-ewma . ,e.emp-p-ewma) (diff-cal-q16 . ,e.diff-cal-q16) (diff-cal-b2-q16 . ,e.diff-cal-b2-q16)
      (tau-b2 . ,(if (fx< (%dflash-active-cert-rank e.prog) 0) (entropy-governor-tau-for-width e.governor 2) (f64vector-ref e.tau-b2-by-cert 0)))
      (tau-b4 . ,(if (fx< (%dflash-active-cert-rank e.prog) 0) (entropy-governor-tau-for-width e.governor 4) (f64vector-ref e.tau-b4-by-cert 0)))
      (tau-b8 . ,(if (fx< (%dflash-active-cert-rank e.prog) 0) (entropy-governor-tau-for-width e.governor 8) (f64vector-ref e.tau-b8-by-cert 0)))
      (tau-b16 . ,(if (fx< (%dflash-active-cert-rank e.prog) 0) (entropy-governor-tau-for-width e.governor 16) (f64vector-ref e.tau-b16-by-cert 0)))
      (tau-exact-b2 . ,(if (fx< (%dflash-active-cert-rank e.prog) 0) (entropy-governor-tau-for-width e.governor 2) (f64vector-ref e.tau-b2-by-cert 2)))
      (tau-exact-b4 . ,(if (fx< (%dflash-active-cert-rank e.prog) 0) (entropy-governor-tau-for-width e.governor 4) (f64vector-ref e.tau-b4-by-cert 2)))
      (tau-exact-b8 . ,(if (fx< (%dflash-active-cert-rank e.prog) 0) (entropy-governor-tau-for-width e.governor 8) (f64vector-ref e.tau-b8-by-cert 2)))
      (tau-exact-b16 . ,(if (fx< (%dflash-active-cert-rank e.prog) 0) (entropy-governor-tau-for-width e.governor 16) (f64vector-ref e.tau-b16-by-cert 2)))
      (frspec-tail-repacks . ,e.frspec-tail-repacks))))

(def (dflash-engine->sub-ms-draft-slot (eng : dflash-block-engine))
  (make-closure-sub-ms-draft-slot-iface
    (lambda (anchor-tok out-toks max-j) (dflash-engine-propose-block! eng anchor-tok out-toks max-j #f))
    (lambda (_toks n-acc) (dflash-engine-commit-wave! eng n-acc)) (lambda () (dflash-engine-reset! eng))))

(.def (DFlashBlockDrafter. self [AlgorithmEngineBase.])
  feature-name: 'dflash-parallel-draft implementation-name: 'dflash-q4gpu-coalesced-block-diffusion-tree-drafter zero-ulp-exact?: #t
  .create: dflash-engine-create .load-safetensors!: dflash-engine-load-safetensors!
  .propose-block!: dflash-engine-propose-block! .propose-tree!: dflash-engine-propose-tree!
  .rollback-ctx!: dflash-engine-rollback-ctx! .as-sub-ms-slot: dflash-engine->sub-ms-draft-slot .stats: dflash-engine-stats)
