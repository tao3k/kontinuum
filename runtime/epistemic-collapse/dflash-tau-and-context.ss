;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Prefill Context Grounding Sync, Periodic-Loop Veto, Tap Hamming Observer,
;;; Cert-Stratified Tau Regime Calibration, ROI Gate, FIFO Drain & Anchor Peek
;;; for `dflash-block-drafter.ss` (`runtime/epistemic-collapse/dflash-tau-and-context.ss`).

(import (only-in :tao3k/kontinuum/std/decoding/objects resolve-tau-observation-cert-rank)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/wavefront/device-program
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-cert-kind
                 pre-wired-expert-slab-driver-res-mass-floor-q16)
        (only-in "eagle-keg3-codec.ss" eagle-hidden-taps-vocab-size)
        (only-in "dflash-config-and-taps.ss"
                 dflash-prefill-ground-plan dflash-effective-chunk-tap-bounds
                 dflash-chunk-ground-plan dflash-tap-sample-fresh?)
        "dflash-tree-builder.ss"
        "dflash-real-ckpt-loader.ss"
        "speculative-roi-gate.ss"
        "dflash-governance-policy.ss"
        "dflash-engine-state.ss"
        "dflash-diffusion-tapes.ss"
        "dflash-ckpt-binding.ss")

(export
  %dflash-active-cert-rank
  %dflash-sync-tau-regime!
  %dflash-tau16-calibrated?
  %dflash-tau-for-width
  dflash-engine-on-prefill-chunk!
  dflash-engine-sync-turn-prefill!
  dflash-engine-sync-prefill-context!
  dflash-engine-veto-periodic-loop!
  dflash-engine-sample-tap-hamming-dist!
  dflash-engine-tau-for-width
  dflash-engine-observe-cert-tau!
  dflash-engine-reset-roi-gate!
  dflash-engine-roi-admit?
  dflash-engine-roi-observe!
  dflash-engine-prefetch-hit?
  dflash-engine-drain-inflight-fifo!
  dflash-engine-reset!
  dflash-engine-peek-frontier-anchors)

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
            ;; (`CoverageExactLmHeadDynamicOovAndAstSpineExtensionLaw.lean` Section 4 + `PCS-4`):
            ;; prevents a prior long-context or prior-topic turn from poisoning a fresh turn!
            (cond
              ((dflash-fresh-turn-calibration-reset-required? st abs-e)
               (set! e.emp-p-ewma 0.72)
               (set! e.diff-cal-q16 78643)
               (set! e.diff-cal-b2-q16 +dflash-cal-b2-q16-init+)
               (set! e.horizon-obs-waves 0)
               (set! e.horizon-sat-streak 0)
               (set! e.oov-pending-rev '())
               (set! e.oov-waves-since-repack 8)
               (set! e.last-shannon-h-mbits -1)
               (set! e.recent-oov-waves 0)
               (set! e.active-k-fr-draft e.K-fr-draft)
               (when (fx> e.max-block-size 0)
                 (set! e.block-size (dflash-initial-active-block-size e.max-block-size)))
               (when (dflash-kv-regime-contraction-detected? abs-e pos)
                 (let* ((ir? (%dflash-inram-strided? e.prog))
                        (cr? (%dflash-coal-ready? e.prog))
                        (vsz (eagle-hidden-taps-vocab-size e.taps)))
                   (do ((lane 0 (fx+ lane 1))) ((fx>= lane 3))
                     (let* ((sl? (dflash-shortlist-tau-prior-active? lane (fx>= e.frspec-ids-bid 0) e.K-fr vsz))
                            (d2  (dflash-kv-regime-tau-damp (f64vector-ref e.tau-b2-by-cert lane)  (dflash-init-tau-for-regime ir? cr? lane 2 sl?)  abs-e pos))
                            (d4  (dflash-kv-regime-tau-damp (f64vector-ref e.tau-b4-by-cert lane)  (dflash-init-tau-for-regime ir? cr? lane 4 sl?)  abs-e pos))
                            (d8  (dflash-kv-regime-tau-damp (f64vector-ref e.tau-b8-by-cert lane)  (dflash-init-tau-for-regime ir? cr? lane 8 sl?)  abs-e pos))
                            (d16 (dflash-kv-regime-tau-damp (f64vector-ref e.tau-b16-by-cert lane) (dflash-init-tau-for-regime ir? cr? lane 16 sl?) abs-e pos)))
                       (let-values (((m2 m4 m8 m16) (dflash-monotone-tau-quad d2 d4 d8 d16)))
                         (f64vector-set! e.tau-b2-by-cert lane m2)
                         (f64vector-set! e.tau-b4-by-cert lane m4)
                         (f64vector-set! e.tau-b8-by-cert lane m8)
                         (f64vector-set! e.tau-b16-by-cert lane m16)))))))
              ((dflash-pcs-topic-shift-cal-reset-required? st abs-e pos)
               ;; Template-header-only topic shift (`PCS-4`): clear stale prior-topic
               ;; acceptance / diffusion / eblk backoff while preserving calibrated `tau`
               ;; and live adaptive `block-size`.
               (set! e.emp-p-ewma 0.72)
               (set! e.diff-cal-q16 78643)
               (set! e.diff-cal-b2-q16 +dflash-cal-b2-q16-init+)
               (set! e.consec-blocks 0)
               (set! e.cooldown-rem 0)
               (set! e.veto-cooldown-rem 0)
               (set! e.backoff-h-mbits 0)
               (set! e.eblk-backoff-cur 0)
               (set! e.pre-draft-skips 0)
               (set! e.last-wave-eblk? #f)
               (set! e.oov-pending-rev '())
               (set! e.oov-waves-since-repack 8)
               (set! e.last-shannon-h-mbits -1)
               (set! e.recent-oov-waves 0)
               (set! e.active-k-fr-draft e.K-fr-draft)
               (set! e.block-size (dflash-turn-horizon-preserved-block-size e.block-size e.max-block-size)))
              (else
               (set! e.block-size (dflash-turn-horizon-preserved-block-size e.block-size e.max-block-size))))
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

(def (%dflash-active-cert-rank prog) => :fixnum
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (if (not (pre-wired-expert-slab-driver? pdrv))
      -1
      (slab-cert-kind-and-floor->rank
        (pre-wired-expert-slab-driver-cert-kind pdrv)
        (pre-wired-expert-slab-driver-res-mass-floor-q16 pdrv)))))

(def (%dflash-sync-tau-regime! (e : dflash-block-engine) (ir? : :boolean) (cr? : :boolean)) => :void
  (cond
    ((and ir? cr? (not e.tau-coal-regime?))
     (set! e.tau-inram-regime? #t)
     (set! e.tau-coal-regime? #t)
     (set! e.tau16-obs-mask 0)
     (let ((vsz (eagle-hidden-taps-vocab-size e.taps)))
       (do ((lane 0 (fx+ lane 1))) ((fx>= lane 3))
         (let* ((sl? (dflash-shortlist-tau-prior-active? lane (fx>= e.frspec-ids-bid 0) e.K-fr vsz))
                (b8  (dflash-init-tau-for-regime #t #t lane 8 sl?))
                (b16 (dflash-init-tau-for-regime #t #t lane 16 sl?))
                (t16 (fl/ (exact->inexact
                            (dflash-zpr-resident-coal-init-tau16-milli
                              sl? lane
                              (inexact->exact (round (fl* b8 1000.0)))
                              (inexact->exact (round (fl* b16 1000.0)))))
                          1000.0)))
           (f64vector-set! e.tau-b2-by-cert lane (dflash-init-tau-for-regime #t #t lane 2 sl?))
           (f64vector-set! e.tau-b4-by-cert lane (dflash-init-tau-for-regime #t #t lane 4 sl?))
           (f64vector-set! e.tau-b8-by-cert lane b8)
           (f64vector-set! e.tau-b16-by-cert lane t16)))))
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
          (when (dflash-zpr-tau16-obs-valid? cold-tape? transient-miss-burst? e.block-size B)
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
                 (t16-valid? (dflash-zpr-tau16-obs-valid? cold-tape? transient-miss-burst? e.block-size B)))
            (unless (and (fx= bk 16) (not t16-valid?))
              (let* ((tv  (case bk
                            ((2)  e.tau-b2-by-cert)
                            ((4)  e.tau-b4-by-cert)
                            ((8)  e.tau-b8-by-cert)
                            (else e.tau-b16-by-cert)))
                     (b16-bit (fxarithmetic-shift-left 1 idx))
                     (first16? (and (fx= bk 16) t16-valid? (fx= (fxand e.tau16-obs-mask b16-bit) 0))))
                (if (and (fx= bk 16) t16-valid?)
                  (let* ((t8-m  (inexact->exact (round (fl* (f64vector-ref e.tau-b8-by-cert idx) 1000.0))))
                         (t16-m (inexact->exact (round (fl* (f64vector-ref e.tau-b16-by-cert idx) 1000.0))))
                         (obs-m (inexact->exact (round (fl* (flmax 1.0 (flmin 6.0 r0)) 1000.0))))
                         (nt16  (fl/ (exact->inexact
                                       (dflash-pcs-unbiased-tau16-observe-milli first16? t8-m t16-m obs-m))
                                     1000.0)))
                    (f64vector-set! e.tau-b16-by-cert idx nt16)
                    (when first16?
                      (set! e.tau16-obs-mask (fxior e.tau16-obs-mask b16-bit))))
                  (let ((r (dflash-robust-tau-obs-ratio (f64vector-ref tv idx) r0)))
                    (dflash-cert-stratified-tau-update! tv eff r)))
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
                  (f64vector-set! e.tau-b16-by-cert idx m16)))))))))
  (void))

;; Unified POO-parameterized zero-regret online DFlash Renewal-Reward ROI gate
;; (`UnifiedSpeculativeRoiGateSafety` + Jensen's Inequality Refutation):
;; demand-driven admission + unbiased `E[T]/E[N]` accounting + Shannon entropy-drop
;; phase-transition wakeup + 1-wave probation fluke rejection.
(def (dflash-engine-reset-roi-gate! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (dflash-engine-sync-regime! e #t)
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
    ;; Preserve hardware-calibrated `tau-b{2,4,8,16}-by-cert` across turn resets whenever
    ;; the residency regime (`inram-strided?`, `coal-ready?`) is unchanged.
    (dflash-engine-sync-regime! e #t)
    (set! e.last-flush-ms 0.0) (set! e.last-obs-ms 0.0)
    (set! e.roi-backoff-h-mbits 0)
    (set! e.last-wave-eblk? #f)
    (set! e.horizon-obs-waves 0)
    (set! e.horizon-sat-streak 0)
    (set! e.prefill-chunk-grounded? #f)
    (set! e.oov-pending-rev '())
    (set! e.oov-waves-since-repack 8)
    (set! e.last-shannon-h-mbits -1)
    (set! e.recent-oov-waves 0)
    (set! e.active-k-fr-draft e.K-fr-draft)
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
