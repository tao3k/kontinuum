;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Parallel Single-Pass Block-Diffusion (`DFlash`) Speculative Drafter
;;; Orchestrator & Canonical Facade (`runtime/epistemic-collapse/dflash-block-drafter.ss`).
;;;
;;; Composes cohesive sub-modules:
;;;   - `dflash-governance-policy.ss`: pure Lean-bound governance, tau-regime & admissibility laws
;;;   - `dflash-engine-state.ss`: struct definitions, buffer/PSO creation, ticket drains & rollback
;;;   - `dflash-diffusion-tapes.ss`: ground packing, cached diffusion tapes & 1-CB fused async prefetch
;;;   - `dflash-ckpt-binding.ss`: safetensors loader, FR-Spec shortlist packer & tap hook installer
;;;   - `dflash-tau-and-context.ss`: prefill grounding sync, tau calibration, ROI gate & anchor peek
;;;
;;; Strictly ZERO engine-side training, ZERO Python, ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-set-live-entropy-mbits!
                 pre-wired-expert-slab-driver-set-live-emp-p-milli!)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/superwave-roofline-policy
                   ewm.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/hardware-roofline-shannon-policy
                   hrs.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/quad-shuffle-roofline-renewal-policy
                   qsr.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/wks-moe-dual-pass-policy
                   wmd.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/adaptive-swizzle-and-wave-confidence-policy
                   aswc.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/contiguous-q6k-shortlist-and-dual-slot-policy
                   q6sl.)
        :std/sync/concurrent
        "dflash-tree-builder.ss"
        "dflash-real-ckpt-loader.ss"
        (only-in "dflash-config-and-taps.ss" dflash-effective-step-obs-ms)
        "features/jacobi-lookahead/types.ss"
        "features/jacobi-lookahead/engine.ss"
        "speculative-roi-gate.ss"
        (only-in "features/jacobi-lookahead/decode-optimality-policy.ss"
                 shannon-bpat-dflash-canary-backoff-next)
        "dflash-governance-policy.ss"
        "dflash-engine-state.ss"
        "dflash-diffusion-tapes.ss"
        "dflash-ckpt-binding.ss"
        "dflash-tau-and-context.ss")

(export +dflash-max-ram-mb+ +dflash-default-block-size+
        (struct-out dflash-layer-bufs) (struct-out dflash-block-engine)
        dflash-select-entropy-gated-span dflash-build-entropy-tree!
        dflash-build-synthetic-safetensors dflash-resolve-companion-path
        dflash-engine-create dflash-engine-load-safetensors!
        dflash-engine-fr-q6kgpu-bid dflash-engine-fr-q6kgpu-len
        dflash-engine-set-frspec-shortlist! dflash-engine-preplan-frspec-async! dflash-engine-refresh-frspec!
        dflash-engine-active-frspec-k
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

(def +dflash-eff-emp-p-milli+ (make-concurrent-table 16 eq? eq?-hash))

(def (dflash-engine-active-frspec-k (eng : dflash-block-engine)
                                    (cert-rank : :fixnum)
                                    (live-h-mbits : :fixnum := -1)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (let* ((eff-h (cond ((fx>= live-h-mbits 0) live-h-mbits)
                        ((fx>= e.last-shannon-h-mbits 0) e.last-shannon-h-mbits)
                        (else 4000)))
           (raw-p (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 e.emp-p-ewma)) 1000.0))))
           (bl-p  (:- (concurrent-table-ref +dflash-eff-emp-p-milli+ eng 0) :fixnum))
           (ep-m  (if (and (fx= cert-rank 0) (fx= e.recent-oov-waves 0))
                    (fxmax raw-p bl-p)
                    raw-p)))
      (qsr.shannon-hyper-calm-frspec-k cert-rank eff-h ep-m e.recent-oov-waves e.K-fr-draft))))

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

;; Pad a Dual-Pass `cur-n in [9..15]` verify tree cleanly up to exact dyadic `tgt = 16`
;; using remaining Pass-2 spine tokens and distinct Pass-1/Pass-2 top-2 branch leaves
;; (`0` non-dyadic cold tape compiles, `0.0 ms` extra GPU tile cost, strictly valid DAG!).
(def (%dflash-dyadic-pad-b16! (e : dflash-block-engine)
                              (out-toks : :s32vector) (out-pars : :s32vector)
                              (cur-n : :fixnum) (br : :fixnum) (tgt : :fixnum)
                              (p2-toks #f) (p2-bd : :fixnum := 0) (p2-k0 : :fixnum := 0))
  (let ((has-edge?
          (lambda (n par tok)
            (let lp ((i 1))
              (cond ((fx>= i n) #f)
                    ((and (fx= (s32vector-ref out-pars i) par)
                          (fx= (s32vector-ref out-toks i) tok))
                     #t)
                    (else (lp (fx+ i 1)))))))
        (n cur-n)
        (b br))
    (when (and (fx< n tgt) (u32vector? p2-toks))
      (let ((pt (:- p2-toks :u32vector)))
        (let lp-sp ((k p2-k0) (par (fx- n 1)))
          (when (and (fx< n tgt) (fx< k p2-bd))
            (let ((tk (u32vector-ref pt (fx* k 2))))
              (if (and (fx>= tk 0) (not (has-edge? n par tk)))
                (begin
                  (s32vector-set! out-toks n tk)
                  (s32vector-set! out-pars n par)
                  (set! n (fx+ n 1))
                  (lp-sp (fx+ k 1) (fx- n 1)))
                (lp-sp (fx+ k 1) par)))))))
    ;; Graft distinct Pass-1 top-2 alternative branches (`depth = 1 .. bd-1`)
    (let ((bd1 e.block-size))
      (do ((d 1 (fx+ d 1))) ((or (fx>= n tgt) (fx>= d bd1)))
        (let ((par (fx- d 1))
              (t2  (u32vector-ref e.host-toks (fx+ (fx* d 2) 1))))
          (when (and (fx< par n) (fx>= t2 0) (not (has-edge? n par t2)))
            (s32vector-set! out-toks n t2)
            (s32vector-set! out-pars n par)
            (set! n (fx+ n 1))
            (set! b (fx+ b 1))))))
    ;; Graft distinct Pass-2 top-2 alternative branches (`k = p2-k0 .. p2-bd-1`)
    (when (and (fx< n tgt) (u32vector? p2-toks))
      (let ((pt (:- p2-toks :u32vector)))
        (do ((k 1 (fx+ k 1))) ((or (fx>= n tgt) (fx>= k p2-bd)))
          (let ((par (fxmin (fx- n 1) (fx- k 1)))
                (t2  (u32vector-ref pt (fx+ (fx* k 2) 1))))
            (when (and (fx>= par 0) (fx>= t2 0) (not (has-edge? n par t2)))
              (s32vector-set! out-toks n t2)
              (s32vector-set! out-pars n par)
              (set! n (fx+ n 1))
              (set! b (fx+ b 1)))))))
    ;; Final distinct root-child fallback if any slot remains
    (let ((bd1 e.block-size))
      (do ((d 1 (fx+ d 1))) ((or (fx>= n tgt) (fx>= d bd1)))
        (let ((tk (u32vector-ref e.host-toks (fx* d 2))))
          (when (and (fx>= tk 0) (not (has-edge? n 0 tk)))
            (s32vector-set! out-toks n tk)
            (s32vector-set! out-pars n 0)
            (set! n (fx+ n 1))
            (set! b (fx+ b 1))))))
    (values n b)))

(def (%dflash-maybe-graft-bimodal-pass2! (e : dflash-block-engine)
                                         (anchor-tok : :fixnum)
                                         (out-toks : :s32vector) (out-pars : :s32vector)
                                         (vn : :fixnum) (br : :fixnum) (el : :flonum)
                                         (cap2 : :fixnum) (res-zm? : :boolean)
                                         (em-m : :fixnum) (eff-ep-m : :fixnum := 0))
  (let ((bd e.block-size))
    (if (or (not res-zm?) (fx< vn 2) (fx>= vn cap2) (fx< bd 8)
            (fx> cap2 (s32vector-length out-toks)) (fx> cap2 (s32vector-length out-pars)))
      (values vn br el)
      (let* ((max-d (fxmin 5 (fx- bd 2)))
             (best-d -1) (best-fi -1) (best-t2 -1) (best-p1m 0) (best-p2m 0)
             (t1-ms    (flmax 1.0 (entropy-tree-governor-t1-ms-ewma e.governor)))
             (cdiff-ms (if (fl> e.clean-diff-ms-ewma 0.01) e.clean-diff-ms-ewma (flmax 1.0 e.last-draft-ms)))
             (cdiff-m  (inexact->exact (round (fl* cdiff-ms 1000.0))))
             (tau-vn   (flmax 1.0 (%dflash-tau-for-width e vn)))
             (tver-m   (inexact->exact (round (fl* (fl* t1-ms tau-vn) 1000.0))))
             (tail-p1m (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 (f32vector-ref e.host-meta (fx* (fx- bd 1) 4)))) 1000.0)))))
        ;; Locate earliest genuine bimodal fork (depth 1..5, `p2 >= 180 && p1 <= 750` per
        ;; `dualBlockPassMode`) on the intact primary spine -- either already forked in Pass-1
        ;; or insertable as a new child of `parent-idx` when `vn + 1 < cap2`.
        (let lp-d ((d 1))
          (when (and (fx<= d max-d) (fx< best-d 0))
            (let* ((p1  (flmax 0.0 (flmin 1.0 (f32vector-ref e.host-meta (fx* d 4)))))
                   (p2  (flmax 0.0 (flmin 1.0 (f32vector-ref e.host-meta (fx+ (fx* d 4) 1)))))
                   (p1m (inexact->exact (round (fl* p1 1000.0))))
                   (p2m (inexact->exact (round (fl* p2 1000.0))))
                   (t1k (u32vector-ref e.host-toks (fx* d 2)))
                   (t2  (u32vector-ref e.host-toks (fx+ (fx* d 2) 1))))
              (if (and (fx>= p2m 180) (fx<= p1m 750) (fx>= t2 0) (not (fx= t2 t1k)))
                (let ((parent-idx (fx- d 1)))
                  (let ((spine-ok?
                          (and (fx< parent-idx vn)
                               (let sp ((j 1))
                                 (cond ((fx> j parent-idx) #t)
                                       ((and (fx= (s32vector-ref out-pars j) (fx- j 1))
                                             (fx= (s32vector-ref out-toks j) (u32vector-ref e.host-toks (fx* j 2))))
                                        (sp (fx+ j 1)))
                                       (else #f)))))
                        (fi (let fnd ((i 1))
                              (cond ((fx>= i vn) -1)
                                    ((and (fx= (s32vector-ref out-pars i) parent-idx)
                                          (fx= (s32vector-ref out-toks i) t2)) i)
                                    (else (fnd (fx+ i 1)))))))
                    (if (and spine-ok? (or (fx>= fi 1) (fx< (fx+ vn 1) cap2)))
                      (begin (set! best-d d) (set! best-fi fi) (set! best-t2 t2)
                             (set! best-p1m p1m) (set! best-p2m p2m))
                      (lp-d (fx+ d 1)))))
                (lp-d (fx+ d 1))))))
        (let* ((dp-env  (getenv "KONTINUUM_DUAL_PASS_B16" #f))
               (dp-on?  (not (and (string? dp-env) (string=? dp-env "0"))))
               (tau8-m  (inexact->exact (round (fl* (flmax 1.0 (%dflash-tau-for-width e 8)) 1000.0))))
               (tau16-m (inexact->exact (round (fl* (flmax 1.0 (%dflash-tau-for-width e 16)) 1000.0))))
               (t8-m    (inexact->exact (round (fl* (fl* t1-ms (flmax 1.0 (%dflash-tau-for-width e 8))) 1000.0))))
               (t16-m   (inexact->exact (round (fl* (fl* t1-ms (flmax 1.0 (%dflash-tau-for-width e 16))) 1000.0))))
               (cd1-m   (if (fl> e.last-obs-ms 0.01)
                          (inexact->exact (round (fl* e.last-obs-ms 1000.0)))
                          0))
               (cd2f-m  (fxmax 1000 cdiff-m))
               (cd2c-m  (fxquotient (fx* cd2f-m 125) 100))
               ;; Compute prefix survival `pp` up to `best-d - 1` and primary spine tip survival `ts`
               (pp-m    (if (fx>= best-d 1)
                          (let lp-p ((j 1) (acc 1.0))
                            (if (fx>= j best-d)
                              (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 acc)) 1000.0)))
                              (lp-p (fx+ j 1) (fl* acc (flmax 0.0 (flmin 1.0 (f32vector-ref e.host-meta (fx* j 4))))))))
                          0))
               (ts-m    (let lp-t ((j 1) (acc 1.0))
                          (if (fx>= j (fxmin vn bd))
                            (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 acc)) 1000.0)))
                            (lp-t (fx+ j 1) (fl* acc (flmax 0.0 (flmin 1.0 (f32vector-ref e.host-meta (fx* j 4)))))))))
               (epc-m   (fxmax em-m eff-ep-m))
               (mode    (if dp-on?
                          (wmd.shannon-dual-pass-superwave-mode
                            res-zm? bd vn cap2 (if (fx>= best-d 1) best-d 0)
                            pp-m best-p1m best-p2m ts-m em-m epc-m
                            t8-m t16-m cd1-m cd2f-m cd2c-m)
                          0))
               (cap-eff (wmd.shannon-dual-pass-verify-cap res-zm? mode vn cap2))
               (dy-env  (getenv "KONTINUUM_DYADIC_B16_FILL" #f))
               (dy-on?  (not (and (string? dy-env) (string=? dy-env "0")))))
          (cond
            ;; Mode 1 (`bimodal-fork-b16`): native `bd=8` prefix-seeded bimodal branch grafted
            ;; into unlocked verify cap `cap-eff <= 16` (eliminating legacy `q-ceil(8) = 8` trap!).
            ((and (fx= mode 1) (fx>= best-d 1) (fx< vn cap-eff)
                  (or (fx>= best-fi 1) (fx< (fx+ vn 1) cap-eff)))
             (let* ((p-len (fx+ best-d 1))
                    (pfx   (make-s32vector p-len 0)))
               (s32vector-set! pfx 0 anchor-tok)
               (do ((j 1 (fx+ j 1))) ((fx>= j best-d))
                 (s32vector-set! pfx j (s32vector-ref out-toks j)))
               (s32vector-set! pfx best-d best-t2)
               (let-values (((dt2 p2-toks p2-meta) (%dflash-run-prefix-seeded-diffusion! e pfx p-len 8)))
                 (if (or (fl< dt2 0.0) (not p2-toks) (not p2-meta))
                   (values vn br el)
                   (let* ((_obs  (set! e.last-obs-ms (fl+ e.last-obs-ms dt2)))
                          (ins?  (fx< best-fi 1))
                          (fi0   (if ins? vn best-fi))
                          (vn1   (if ins? (fx+ vn 1) vn))
                          (br1   (if ins? (fx+ br 1) br))
                          (p2-f  (fl/ (exact->inexact best-p2m) 1000.0))
                          (el1   (if ins? (fl+ el p2-f) el)))
                     (when ins?
                       (s32vector-set! out-toks fi0 best-t2)
                       (s32vector-set! out-pars fi0 (fx- best-d 1)))
                     (let lp-g ((k p-len) (cur-n vn1) (par fi0) (surv p2-f) (add-el 0.0))
                       (if (or (fx>= k bd) (fx>= cur-n cap-eff))
                         (let* ((tgt (if dy-on? (aswc.shannon-dyadic-superwave-fill-target res-zm? cur-n cap-eff) cur-n)))
                           (let-values (((fn fbr)
                                         (if (fx> tgt cur-n)
                                           (%dflash-dyadic-pad-b16! e out-toks out-pars cur-n br1 tgt p2-toks bd k)
                                           (values cur-n br1))))
                             (let ((added-n (fx- fn vn)))
                               (when (fx> added-n 0)
                                 (set! e.pass2-fires (fx+ e.pass2-fires 1))
                                 (set! e.pass2-grafted-nodes (fx+ e.pass2-grafted-nodes added-n)))
                               (values fn fbr (fl+ el1 add-el)))))
                         (let ((pk (flmax 0.0 (flmin 1.0 (f32vector-ref p2-meta (fx* k 4)))))
                               (tk (u32vector-ref p2-toks (fx* k 2))))
                           (if (or (fl< pk 0.25) (fx< tk 0))
                             (let* ((tgt (if dy-on? (aswc.shannon-dyadic-superwave-fill-target res-zm? cur-n cap-eff) cur-n)))
                               (let-values (((fn fbr)
                                             (if (fx> tgt cur-n)
                                               (%dflash-dyadic-pad-b16! e out-toks out-pars cur-n br1 tgt p2-toks bd k)
                                               (values cur-n br1))))
                                 (let ((added-n (fx- fn vn)))
                                   (when (fx> added-n 0)
                                     (set! e.pass2-fires (fx+ e.pass2-fires 1))
                                     (set! e.pass2-grafted-nodes (fx+ e.pass2-grafted-nodes added-n)))
                                   (values fn fbr (fl+ el1 add-el)))))
                             (let ((ns (fl* surv pk)))
                               (s32vector-set! out-toks cur-n tk)
                               (s32vector-set! out-pars cur-n par)
                               (lp-g (fx+ k 1) (fx+ cur-n 1) cur-n ns (fl+ add-el ns))))))))))))
            ((and (fx= mode 2) (fx= bd 8) (fx>= vn 4) (fx<= vn 8) (fx>= cap-eff 16) (fx< vn cap-eff))
             ;; Mode 2 (`cascade-spine-b16`): prefix-seeded `bd=16, pfx-n=vn` spine cascade
             ;; keeping native `bd=8` Pass-1 tokens `[0..vn-1]` unpolluted and conditioning `[vn..15]`.
             (let* ((p-len vn)
                    (pfx   (make-s32vector p-len 0)))
               (do ((j 0 (fx+ j 1))) ((fx>= j p-len))
                 (s32vector-set! pfx j (s32vector-ref out-toks j)))
               (let-values (((dt2 p2-toks p2-meta) (%dflash-run-prefix-seeded-diffusion! e pfx p-len 16)))
                 (if (or (fl< dt2 0.0) (not p2-toks) (not p2-meta))
                   (values vn br el)
                   (begin
                     (set! e.last-obs-ms (fl+ e.last-obs-ms dt2))
                     (let lp-c ((k p-len) (cur-n vn) (par (fx- vn 1))
                                (surv (fl/ (exact->inexact ts-m) 1000.0)) (add-el 0.0))
                       (if (or (fx>= k 16) (fx>= cur-n cap-eff))
                         (let* ((tgt (if dy-on? (aswc.shannon-dyadic-superwave-fill-target res-zm? cur-n cap-eff) cur-n)))
                           (let-values (((fn fbr)
                                         (if (fx> tgt cur-n)
                                           (%dflash-dyadic-pad-b16! e out-toks out-pars cur-n br tgt p2-toks 16 k)
                                           (values cur-n br))))
                             (let ((added-n (fx- fn vn)))
                               (when (fx> added-n 0)
                                 (set! e.pass2-fires (fx+ e.pass2-fires 1))
                                 (set! e.pass2-grafted-nodes (fx+ e.pass2-grafted-nodes added-n)))
                               (values fn fbr (fl+ el add-el)))))
                         (let ((pk (flmax 0.0 (flmin 1.0 (f32vector-ref p2-meta (fx* k 4)))))
                               (tk (u32vector-ref p2-toks (fx* k 2))))
                           (if (or (fl< pk 0.20) (fx< tk 0))
                             (let* ((tgt (if dy-on? (aswc.shannon-dyadic-superwave-fill-target res-zm? cur-n cap-eff) cur-n)))
                               (let-values (((fn fbr)
                                             (if (fx> tgt cur-n)
                                               (%dflash-dyadic-pad-b16! e out-toks out-pars cur-n br tgt p2-toks 16 k)
                                               (values cur-n br))))
                                 (let ((added-n (fx- fn vn)))
                                   (when (fx> added-n 0)
                                     (set! e.pass2-fires (fx+ e.pass2-fires 1))
                                     (set! e.pass2-grafted-nodes (fx+ e.pass2-grafted-nodes added-n)))
                                   (values fn fbr (fl+ el add-el)))))
                             (let ((ns (fl* surv pk)))
                               (s32vector-set! out-toks cur-n tk)
                               (s32vector-set! out-pars cur-n par)
                               (lp-c (fx+ k 1) (fx+ cur-n 1) cur-n ns (fl+ add-el ns))))))))))))
            (else (values vn br el))))))))

(def (dflash-engine-propose-tree! (eng : dflash-block-engine) (anchor-tok : :fixnum) (out-toks : :s32vector) (out-pars : :s32vector) (cap : :fixnum) (allow-branch? : :boolean := #t) (force-unthrottled? : :boolean := #f) (superwave-cap : :fixnum := 0))
  (using (e eng :- dflash-block-engine)
    (set! e.last-obs-ms (dflash-effective-step-obs-ms #f 0.0))
    (set! e.last-flush-ms 0.0)
    (if (or (not e.has-weights?) (fx<= cap 1) (fx> (+ e.ctx-len e.pending-stash e.block-size) e.max-ctx)) (values 1 0 1.0)
      (let* ((res-zm? (%dflash-resident-zero-miss? e.prog))
             (lh-ok?  (entropy-tree-governor-live-h-valid? e.governor))
             (lh-mb   (if lh-ok? (inexact->exact (round (fl* (entropy-tree-governor-live-h-ewma e.governor) 1000.0))) 0)))
        ;; Probation wakeup during an `eblk` pause requires genuinely elevated entry entropy
        ;; (`backoff-h-mbits > wake-cap`) AND a `>= 0.25 bit` drop into the calm regime,
        ;; preventing calm-entry `eblk` streaks from cancelling `cooldown-rem` every wave.
        (when (and (not force-unthrottled?)
                   res-zm? (fx= e.veto-cooldown-rem 0)
                   (dflash-ebc-calm-backoff-wakeup-admissible?
                     e.cooldown-rem e.eblk-backoff-cur lh-ok? lh-mb e.backoff-h-mbits))
          (let-values (((np nc nb) (dflash-inram-eblk-probation-wakeup-state e.consec-blocks e.eblk-backoff-cur)))
            (set! e.cooldown-rem np)
            (set! e.backoff-h-mbits 0)
            (set! e.consec-blocks nc)
            (set! e.eblk-backoff-cur nb)))
        ;; Single-authority governor + bounded resident zero-miss `eblk` short pause (`<= 3` waves)
        ;; & monotone tau(2)-aware pre-draft Shannon cap (relational non-interference across
        ;; In-RAM strided and Full-Pyramid zero-miss topologies; partial Over-RAM stays protected).
        (let* ((canary  (if res-zm? 4 8))
               (pf-hit? (dflash-prefetch-reuse-admissible?
                          e.prefetch-valid? e.prefetch-anchor e.prefetch-epoch e.prefetch-tk
                          anchor-tok e.ctx-epoch e.pending-stash (fx> e.veto-cooldown-rem 0) #f
                          e.prefetch-bd e.block-size))
               (tau2-m  (inexact->exact (round (fl* (%dflash-tau-for-width e 2) 1000.0))))
               (tau8-m  (inexact->exact (round (fl* (%dflash-tau-for-width e 8) 1000.0))))
               (tau-eff (dflash-effective-predraft-tau-milli tau2-m tau8-m e.block-size))
               (h-cap   (dflash-shannon-predraft-h-cap-mbits tau-eff))
               (overram-pre-ok?
                 (or res-zm?
                     (shannon-dflash-adaptive-pre-draft-admissible? #f lh-ok? lh-mb e.pre-draft-skips canary force-unthrottled?)))
               (inram-pre-ok?
                 (or (not res-zm?)
                     (and (or force-unthrottled? (fx= e.cooldown-rem 0))
                          (dflash-inram-unprefetched-predraft-admissible?
                            pf-hit? lh-ok? lh-mb e.pre-draft-skips canary force-unthrottled? h-cap))))
               (adm? (and inram-pre-ok?
                          (dflash-single-authority-admissible? res-zm? force-unthrottled? #t e.veto-cooldown-rem e.cooldown-rem overram-pre-ok?))))
          (if (not adm?)
            (let ((had-vcd? (fx> e.veto-cooldown-rem 0))
                  (had-cd?  (fx> e.cooldown-rem 0)))
              (when had-vcd?
                (set! e.veto-cooldown-rem (fx- e.veto-cooldown-rem 1)))
              (when had-cd?
                (set! e.cooldown-rem (fx- e.cooldown-rem 1)))
              (when (dflash-cooldown-skip-increment-admissible?
                      had-vcd? had-cd? res-zm? overram-pre-ok? inram-pre-ok?
                      e.veto-cooldown-rem e.cooldown-rem)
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
                         (cold-fn (if (or force-unthrottled? res-zm?)
                                    #f
                                    (lambda (depth is-fork? prob)
                                      (dflash-tree-node-cold-byte-admissible? #f depth is-fork? prob)))))
                    (set! e.last-p1-prob (flmax 0.0 (flmin 1.0 (f32vector-ref e.host-meta 4))))
                    (let* ((p1m   (inexact->exact (round (fl* e.last-p1-prob 1000.0))))
                           (p2m   (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 (f32vector-ref e.host-meta 5))) 1000.0))))
                           (h-mb  (hrs.shannon-entropy-mbits-from-probs p1m p2m))
                           (pdrv  (pre-wired-expert-slab-driver-for-prog e.prog))
                           (ck-rk (let ((rk (%dflash-active-cert-rank e.prog))) (if (fx< rk 0) 2 rk)))
                           (ts-p1 (let lp-ts ((j 1) (acc 1.0))
                                    (if (fx>= j e.block-size)
                                      (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 acc)) 1000.0)))
                                      (lp-ts (fx+ j 1) (fl* acc (flmax 0.0 (flmin 1.0 (f32vector-ref e.host-meta (fx* j 4)))))))))
                           (wc-on? (let ((ev (getenv "KONTINUUM_WAVE_CONF_BLEND" #f)))
                                     (not (and (string? ev) (string=? ev "0")))))
                           (eff-ep (if wc-on?
                                     (q6sl.shannon-width-normalized-effective-confidence-milli
                                       res-zm? ck-rk #t h-mb em-m ts-p1 (fxmax 1 (fx- e.block-size 1)) e.recent-oov-waves)
                                     em-m)))
                      (set! e.last-shannon-h-mbits h-mb)
                      (concurrent-table-set! +dflash-eff-emp-p-milli+ eng eff-ep)
                      (when (pre-wired-expert-slab-driver? pdrv)
                        (pre-wired-expert-slab-driver-set-live-entropy-mbits! pdrv h-mb)
                        (pre-wired-expert-slab-driver-set-live-emp-p-milli! pdrv eff-ep))
                      (set! e.active-k-fr-draft
                        (qsr.shannon-hyper-calm-frspec-k ck-rk h-mb eff-ep e.recent-oov-waves e.K-fr-draft)))
                    (let-values (((vn0 br0 el0)
                                  (dflash-build-entropy-tree! anchor-tok e.host-toks e.host-meta e.block-size out-toks out-pars cap dt-ms
                                    (entropy-tree-governor-t1-ms-ewma e.governor) (lambda (B) (%dflash-tau-for-width e B))
                                    allow-branch? force-unthrottled? 0.02 e.max-obs-frac cal e.diff-cal-q16 cold-fn #t e.tree-scratch e.emp-p-ewma e.diff-cal-b2-q16
                                    (and (pre-wired-expert-slab-driver-for-prog e.prog) #t)
                                    res-zm?)))
                      ;; Resident zero-miss multi-width sunk-cost dominance rescue (`1 | 2 | 4`),
                      ;; strictly fail-closed (`1`) on partial Over-RAM (`residentSunkCostRescueWidth`).
                      (let-values (((vn br el)
                                    (if (and (fx<= vn0 1)
                                             (fx>= e.block-size 2)
                                             (fx>= cap 2))
                                      (let* ((aw     (fxmin (fxmin cap e.block-size)
                                                            (fxmin (s32vector-length out-toks)
                                                                   (fxmin (s32vector-length out-pars)
                                                                          (fxquotient (u32vector-length e.host-toks) 2)))))
                                             (t1-ms  (flmax 0.5 (entropy-tree-governor-t1-ms-ewma e.governor)))
                                             (p1-m   (inexact->exact (round (fl* e.last-p1-prob 1000.0))))
                                             (tau2-m (inexact->exact (round (fl* (flmax 1.0 (%dflash-tau-for-width e 2)) 1000.0))))
                                             (tau4-m (inexact->exact (round (fl* (flmax 1.0 (%dflash-tau-for-width e 4)) 1000.0))))
                                             (cobs-m (inexact->exact (round (fl* (fl/ (flmax 0.0 dt-ms) t1-ms) 1000.0))))
                                             (rw     (ewm.resident-sunk-cost-rescue-width
                                                       res-zm? #t aw p1-m em-m e.diff-cal-b2-q16 tau2-m tau4-m cobs-m)))
                                        (if (fx> rw 1)
                                          (let ((ok? (let chk ((j 1))
                                                       (or (fx>= j rw)
                                                           (and (fx>= (u32vector-ref e.host-toks (fx* j 2)) 0)
                                                                (chk (fx+ j 1)))))))
                                            (if ok?
                                              (begin
                                                (s32vector-set! out-toks 0 anchor-tok)
                                                (s32vector-set! out-pars 0 -1)
                                                (do ((j 1 (fx+ j 1))) ((fx>= j rw))
                                                  (s32vector-set! out-toks j (u32vector-ref e.host-toks (fx* j 2)))
                                                  (s32vector-set! out-pars j (fx- j 1)))
                                                (values rw 0 (fl+ 1.0 e.last-p1-prob)))
                                              (values vn0 br0 el0)))
                                          (values vn0 br0 el0)))
                                      (values vn0 br0 el0))))
                        ;; Prefix-seeded bimodal fork continuation (`dual_block_pass_mode == 1`):
                        ;; strictly gated on resident zero-miss topologies (`Over-RAM` fail-closed `0`).
                        (let-values (((vn br el)
                                      (if (and (fx> vn 1) (not force-unthrottled?) res-zm? allow-branch?)
                                        (%dflash-maybe-graft-bimodal-pass2!
                                          e anchor-tok out-toks out-pars vn br el
                                          (fxmin 32 (fxmax cap superwave-cap)) res-zm? em-m
                                          (:- (concurrent-table-ref +dflash-eff-emp-p-milli+ eng em-m) :fixnum))
                                        (values vn br el))))
                        (set! e.last-el el)
                        (if (fx<= vn 1)
                        ;; Single-Authority Governance: never decay `emp-p-ewma` on unverified
                        ;; blocked waves; on resident zero-miss topologies (`InRamStrided` and
                        ;; `FullPyramidZeroMiss`), `eblk` is governed solely by bounded resident
                        ;; backoff (`2 -> 3` waves), while partial Over-RAM keeps ROI cold-DMA
                        ;; protection active.
                        (let ((b-cd (if res-zm? 4 8))
                              (m-cd (dflash-canary-cooldown-cap res-zm?)))
                          (set! e.last-wave-eblk? #t)
                          (set! e.emp-p-ewma (dflash-next-emp-p-ewma e.emp-p-ewma #f 0.0))
                          (set! e.entropy-blocked (fx+ e.entropy-blocked 1))
                          (when (dflash-roi-observe-admissible? res-zm? #f force-unthrottled?)
                            (dflash-engine-roi-observe! eng #f 1 dt-ms 0.0 0.0 #f))
                          (if res-zm?
                            (let-values (((nc np ncur) (dflash-ebc-resident-backoff-next #t e.consec-blocks e.eblk-backoff-cur)))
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
                                      (if res-zm?
                                        (dflash-ebc-resident-backoff-next #f e.consec-blocks e.eblk-backoff-cur)
                                        (let-values (((c2 d2) (shannon-bpat-dflash-canary-backoff-next #f e.consec-blocks 3 (if res-zm? 4 8) (dflash-canary-cooldown-cap res-zm?))))
                                          (values c2 d2 0)))))
                          (set! e.last-wave-eblk? #f)
                          (set! e.consec-blocks nc)
                          (set! e.eblk-backoff-cur ncur)
                          (set! e.last-prop-n vn)
                          (set! e.last-prop-br br)
                          (set! e.total-proposed (fx+ e.total-proposed (fx- vn 1)))
                          (set! e.total-tree-forks (fx+ e.total-tree-forks br)) (values vn br el))))))))))))))))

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
               (nblk0    (dflash-bellman-horizon-block-size
                           e.max-block-size e.block-size need-k nobs nsat
                           next-p (%dflash-tau-for-width e 8) (%dflash-tau-for-width e 16)
                           c-d max-verify-cap t16-cal?))
               (nblk1    (if (and (fx= nblk0 8)
                                  (dflash-zpr-wide-horizon-probe-admissible?
                                    e.max-block-size e.block-size t16-cal? nobs
                                    (%dflash-resident-zero-miss? e.prog)
                                    (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 next-p)) 1000.0)))
                                    need-k max-verify-cap))
                           16
                           nblk0))
               (nblk     (let* ((res-zm? (%dflash-resident-zero-miss? e.prog))
                                (eff-mb  (if (and (fx> max-verify-cap 0) (fx< max-verify-cap e.max-block-size))
                                           max-verify-cap e.max-block-size))
                                (ep-m    (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 next-p)) 1000.0))))
                                (t8-m    (inexact->exact (round (fl* (flmax 0.0 (%dflash-tau-for-width e 8)) 1000.0))))
                                (t16-m   (if t16-cal?
                                           (inexact->exact (round (fl* (flmax 0.0 (%dflash-tau-for-width e 16)) 1000.0)))
                                           0))
                                (cd-m    (inexact->exact (round (fl* (flmax 0.0 c-d) 1000.0))))
                                (cd8-m   (if (fx> e.block-size 8) (quotient (* cd-m 86) 100) cd-m))
                                (cd16-m  (if (fx> e.block-size 8) cd-m (quotient (* cd-m 116) 100)))
                                (prom    (qsr.shannon-renewal-superwave-block
                                           res-zm? nblk1 eff-mb ep-m t8-m t16-m cd8-m cd16-m)))
                           (if res-zm? prom nblk1))))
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

(def (dflash-engine-stats (eng : dflash-block-engine)) => :list
  (using (e eng :- dflash-block-engine)
    `((has-weights? . ,e.has-weights?) (real-mtap? . ,e.real-mtap?) (packed-q4gpu? . ,e.packed-q4gpu?)
      (fr-q4gpu? . ,(fx>= e.fr-q4gpu-bid 0)) (fr-q6kgpu? . ,(fx>= (dflash-engine-fr-q6kgpu-bid eng) 0)) (k-fr . ,e.K-fr) (k-fr-draft . ,e.K-fr-draft) (use-full-vocab? . ,e.use-full-vocab?)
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
      (frspec-tail-repacks . ,e.frspec-tail-repacks)
      (last-shannon-h-mbits . ,e.last-shannon-h-mbits)
      (active-k-fr-draft . ,e.active-k-fr-draft)
      (recent-oov-waves . ,e.recent-oov-waves)
      (pass2-fires . ,e.pass2-fires)
      (pass2-grafted-nodes . ,e.pass2-grafted-nodes))))

(def (dflash-engine->sub-ms-draft-slot (eng : dflash-block-engine))
  (make-closure-sub-ms-draft-slot-iface
    (lambda (anchor-tok out-toks max-j) (dflash-engine-propose-block! eng anchor-tok out-toks max-j #f))
    (lambda (_toks n-acc) (dflash-engine-commit-wave! eng n-acc)) (lambda () (dflash-engine-reset! eng))))

(.def (DFlashBlockDrafter. self [AlgorithmEngineBase.])
  feature-name: 'dflash-parallel-draft implementation-name: 'dflash-q4gpu-coalesced-block-diffusion-tree-drafter zero-ulp-exact?: #t
  .create: dflash-engine-create .load-safetensors!: dflash-engine-load-safetensors!
  .propose-block!: dflash-engine-propose-block! .propose-tree!: dflash-engine-propose-tree!
  .rollback-ctx!: dflash-engine-rollback-ctx! .as-sub-ms-slot: dflash-engine->sub-ms-draft-slot .stats: dflash-engine-stats)
