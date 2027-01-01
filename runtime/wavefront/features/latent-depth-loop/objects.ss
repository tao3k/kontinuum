;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/objects
;;; Feature:   `(wavefront +latent-depth-loop)` — Live GPU On-Chip Continuous Latent
;;;            Depth Loop (`gdn_ro_mode = 1`), Lyapunov Period `p <= 3` `M-Cone` Dark-Slot
;;;            Bifurcation, and Maxwell's Demon Vocab-Quotient GPU Gate Executor.

(import :std/sync/concurrent
        (only-in :clan/poo/object .o object?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/latent-loop-bellman-tiles
                 emit-latent-loop-bellman-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/vocab-quotient-lmhead-tiles
                 emit-vocab-quotient-lmhead-tiles-ast)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/interface MetalTileLowering.)
        "../../device-program.ss"
        "../../graph-dispatch-encoder.ss"
        "./types.ss"
        "./func.ss")

(export
  latent-depth-loop-attach!
  latent-depth-loop-reset!
  latent-depth-loop-step-gpu!
  latent-depth-loop-run-until-exit!
  vocab-quotient-demon-gpu-eval!
  latent-depth-loop-close!
  latent-depth-loop-stats
  LatentDepthLoopFeatureExports
  EnableLatentDepthLoopFeature)

(declare (block) (standard-bindings) (extended-bindings))

(def (%resolve-spacetime-psos! prog)
  (let ((pt (gpu-prog-resolve-pso! prog 1 "mg_latent_rms_sphere_guard_and_tap" -1 0 0 0 0))
        (pg (gpu-prog-resolve-pso! prog 1 "mg_latent_bellman_loop_gate" -1 0 0 0 0))
        (pd (gpu-prog-resolve-pso! prog 1 "mg_dflash_midstep_drift_fault_gate" -1 0 0 0 0))
        (vh (gpu-prog-resolve-pso! prog 1 "mg_vq_hot_shortlist_argmax" -1 0 0 0 0))
        (vd (gpu-prog-resolve-pso! prog 1 "mg_vq_cold_cluster_demon_gate" -1 0 0 0 0)))
    (if (and (fx>= pt 0) (fx>= pg 0) (fx>= pd 0) (fx>= vh 0) (fx>= vd 0))
      (values pt pg pd vh vd)
      (let* ((msl (render-msl-ast
                    (cons 'msl-unit
                          (append '((include "<metal_stdlib>") (using metal))
                                  (emit-latent-loop-bellman-tiles-ast MetalTileLowering.)
                                  (emit-vocab-quotient-lmhead-tiles-ast MetalTileLowering.)))))
             (rc  (gpu-prog-load-library! prog 6 msl 1)))
        (if (fx< rc 0)
          (values -1 -1 -1 -1 -1)
          (values (gpu-prog-resolve-pso! prog 6 "mg_latent_rms_sphere_guard_and_tap" -1 0 0 0 0)
                  (gpu-prog-resolve-pso! prog 6 "mg_latent_bellman_loop_gate" -1 0 0 0 0)
                  (gpu-prog-resolve-pso! prog 6 "mg_dflash_midstep_drift_fault_gate" -1 0 0 0 0)
                  (gpu-prog-resolve-pso! prog 6 "mg_vq_hot_shortlist_argmax" -1 0 0 0 0)
                  (gpu-prog-resolve-pso! prog 6 "mg_vq_cold_cluster_demon_gate" -1 0 0 0 0)))))))

(def (latent-depth-loop-attach!
       prog (hidden-dim : :fixnum)
       tap-dim:          (tap-dim : :fixnum := 32)
       max-steps:        (max-steps : :fixnum := 6)
       trained-adapter?: (trained? : :boolean := #f)
       max-drift-ratio:  (max-drift : :flonum := 1.15)
       cycle-eps-sq:     (cycle-eps : :flonum := 1.0e-4)
       calm-floor-mbits: (calm-mbits : :fixnum := 900)) => latent-depth-loop-gpu-ctx
  (let-values (((pt pg pd vh vd) (%resolve-spacetime-psos! prog)))
    (when (or (fx< pt 0) (fx< pg 0))
      (error "latent-depth-loop-attach!: failed to resolve latent-loop Metal PSOs" pt pg))
    (let* ((td    (fxmax 1 (fxmin hidden-dim tap-dim)))
           (btap  (gpu-prog-alloc-buf! prog (fxmax 64 (fx* (fx* 4 td) 4)) 0))
           (bmet  (gpu-prog-alloc-buf! prog 64 0))
           (bbell (gpu-prog-alloc-buf! prog 64 0))
           (bverd (gpu-prog-alloc-buf! prog 64 0))
           (bind  (gpu-prog-alloc-buf! prog 64 0)))
      (make-latent-depth-loop-gpu-ctx
        prog hidden-dim td (fxmax 1 max-steps) trained?
        (exact->inexact max-drift) (exact->inexact cycle-eps) (fxmax 0 calm-mbits)
        pt pg pd vh vd
        btap bmet bbell bverd bind
        (make-u8vector 512 0) (make-u32vector 16 0) (make-f32vector 4 0.0)
        (make-u32vector 4 0) (make-u32vector 4 0)
        0.0 0 0 0 0 0 #f))))

(def (latent-depth-loop-reset! (ctx : latent-depth-loop-gpu-ctx)) => :void
  (using (c ctx :- latent-depth-loop-gpu-ctx)
    (set! c.rms-anchor 0.0)
    (set! c.step-idx 0))
  (void))

;; Execute ONE coordinate-frozen (`gdn_ro_mode = 1`) GPU latent-loop step:
;;   1. `mg_latent_rms_sphere_guard_and_tap` reduces RMS norm & period-(1,2,3) L2^2 distances on `X_bid`.
;;   2. `mg_latent_bellman_loop_gate` evaluates sphere guard + entropy collapse + period `p <= 3` cycle + Bellman stopping.
;; Strictly preserves `gpu-prog-pos` (`kv_pos` & `rope_pos` frozen!).
(def (latent-depth-loop-step-gpu!
       (ctx : latent-depth-loop-gpu-ctx) (x-buf-id : :fixnum)
       (live-h-mbits : :fixnum)
       total-cost: (total-cost : :fixnum := 100)
       step-cost:  (step-cost : :fixnum := 12)
       cur-acc:    (cur-acc : :fixnum := 3)
       marg-gain:  (marg-gain : :fixnum := 2)
       blk-width:  (blk-width : :fixnum := 8)) => latent-depth-loop-receipt
  (using (c ctx :- latent-depth-loop-gpu-ctx)
    (let* ((pre-pos  (gpu-prog-pos c.prog))
           (prev-ro  (gpu-program-wave-gdn-readonly? c.prog))
           (tape     c.tape-u8)
           (anchored? (or (fx> c.step-idx 0) (fl> c.rms-anchor 0.0))))
      (set! (gpu-program-wave-gdn-readonly? c.prog) 1)
      ;; Dispatch 0: Tap + RMS norm + period-(1,2,3) L2^2 distances
      (pack-gpu-dispatch-256b!
        tape 0 +dev-disp-tg+ c.pso-tap 1 1 1 128 1 1
        (list (list 0 (bitwise-ior +dev-buf-device+ x-buf-id))
              (list 1 (bitwise-ior +dev-buf-device+ c.b-tap-ring))
              (list 2 (bitwise-ior +dev-buf-device+ c.b-metrics)))
        (list (list 3 c.hidden-dim) (list 4 c.tap-dim) (list 5 c.step-idx)))
      (if anchored?
        ;; Fused 1-CB path (`2 CB -> 1 CB`, `2 syncs -> 1 sync`): `rms-anchor` is
        ;; already fixed from step 0 and `b-bellman` has zero dependency on `b-metrics`,
        ;; so both `pso-tap` (rec 0) and `pso-gate` (rec 1) execute sequentially in ONE CB!
        (begin
          (latent-depth-pack-bellman-u32!
            c.bellman-u32 c.step-idx c.max-steps live-h-mbits c.calm-floor-mbits
            total-cost step-cost cur-acc marg-gain blk-width)
          (gpu-prog-write-u32! c.prog c.b-bellman 0 c.bellman-u32 9)
          (pack-gpu-dispatch-256b!
            tape 1 +dev-disp-tg+ c.pso-gate 1 1 1 32 1 1
            (list (list 0 (bitwise-ior +dev-buf-device+ c.b-metrics))
                  (list 1 (bitwise-ior +dev-buf-device+ c.b-bellman))
                  (list 2 (bitwise-ior +dev-buf-device+ c.b-verdict))
                  (list 3 (bitwise-ior +dev-buf-device+ c.b-indir)))
            (list (list 4 (f32->u32-bits c.rms-anchor))
                  (list 5 (f32->u32-bits c.max-drift-ratio))
                  (list 6 (f32->u32-bits c.cycle-eps-sq))
                  (list 7 (if c.trained-adapter? 1 0))))
          (let* ((tk (gpu-prog-submit-tape! c.prog tape 2))
                 (_w (when (fx>= tk 0) (gpu-prog-wait-ticket! c.prog tk))))
            (gpu-prog-release-tickets! c.prog)
            (gpu-prog-read-f32! c.prog c.b-metrics 0 c.metrics-f32 4)
            (gpu-prog-read-u32! c.prog c.b-verdict 0 c.verdict-u32 1)
            (gpu-prog-read-u32! c.prog c.b-indir   0 c.indir-u32   3)))
        ;; Step-0 anchor capture path: must observe `rms-cur` to initialize `rms-anchor`.
        (begin
          (let* ((tk0 (gpu-prog-submit-tape! c.prog tape 1))
                 (_w0 (when (fx>= tk0 0) (gpu-prog-wait-ticket! c.prog tk0))))
            (gpu-prog-release-tickets! c.prog)
            (gpu-prog-read-f32! c.prog c.b-metrics 0 c.metrics-f32 4))
          (let ((rms0 (f32vector-ref c.metrics-f32 0)))
            (set! c.rms-anchor (if (fl> rms0 0.0) rms0 1.0)))
          (latent-depth-pack-bellman-u32!
            c.bellman-u32 c.step-idx c.max-steps live-h-mbits c.calm-floor-mbits
            total-cost step-cost cur-acc marg-gain blk-width)
          (gpu-prog-write-u32! c.prog c.b-bellman 0 c.bellman-u32 9)
          ;; Dispatch 1: Bellman + Lyapunov period-(1,2,3) + Mode-A sphere indirect gate
          (pack-gpu-dispatch-256b!
            tape 0 +dev-disp-tg+ c.pso-gate 1 1 1 32 1 1
            (list (list 0 (bitwise-ior +dev-buf-device+ c.b-metrics))
                  (list 1 (bitwise-ior +dev-buf-device+ c.b-bellman))
                  (list 2 (bitwise-ior +dev-buf-device+ c.b-verdict))
                  (list 3 (bitwise-ior +dev-buf-device+ c.b-indir)))
            (list (list 4 (f32->u32-bits c.rms-anchor))
                  (list 5 (f32->u32-bits c.max-drift-ratio))
                  (list 6 (f32->u32-bits c.cycle-eps-sq))
                  (list 7 (if c.trained-adapter? 1 0))))
          (let* ((tk1 (gpu-prog-submit-tape! c.prog tape 1))
                 (_w1 (when (fx>= tk1 0) (gpu-prog-wait-ticket! c.prog tk1))))
            (gpu-prog-release-tickets! c.prog)
            (gpu-prog-read-u32! c.prog c.b-verdict 0 c.verdict-u32 1)
            (gpu-prog-read-u32! c.prog c.b-indir   0 c.indir-u32   3))))
      (let* ((rms-cur (f32vector-ref c.metrics-f32 0))
             (d1-sq   (f32vector-ref c.metrics-f32 1))
             (d2-sq   (f32vector-ref c.metrics-f32 2))
             (d3-sq   (f32vector-ref c.metrics-f32 3))
             (vcode   (u32vector-ref c.verdict-u32 0))
             (icnt    (u32vector-ref c.indir-u32 0))
             (post-pos (gpu-prog-pos c.prog))
             (frozen? (fx= pre-pos post-pos)))
        (set! (gpu-program-wave-gdn-readonly? c.prog) prev-ro)
        (set! c.step-idx (fx+ c.step-idx 1))
        (set! c.total-steps (fx+ c.total-steps 1))
        (cond
          ((fx= vcode +latent-verdict-mcone-bifurc+)    (set! c.mcone-bifurcs (fx+ c.mcone-bifurcs 1)))
          ((fx= vcode +latent-verdict-dflash-exit+)     (set! c.dflash-exits  (fx+ c.dflash-exits 1)))
          ((fx= vcode +latent-verdict-sphere-fallback+) (set! c.sphere-fallbacks (fx+ c.sphere-fallbacks 1))))
        (make-latent-depth-loop-receipt
          c.step-idx vcode (latent-verdict-code->symbol vcode)
          (fx= vcode +latent-verdict-mcone-bifurc+)
          frozen? 1 c.rms-anchor rms-cur d1-sq d2-sq d3-sq icnt)))))

;; Run bounded coordinate-frozen GPU latent refinement loop until Bellman stop,
;; entropy collapse (`MCDE`), sphere guard, or period `p <= 3` `M-Cone` bifurcation.
(def (latent-depth-loop-run-until-exit!
       (ctx : latent-depth-loop-gpu-ctx) (x-buf-id : :fixnum)
       (step-refine-fn : :t) (entropy-fn : :t)
       total-cost: (total-cost : :fixnum := 100)
       step-cost:  (step-cost : :fixnum := 12)
       cur-acc:    (cur-acc : :fixnum := 3)
       marg-gain:  (marg-gain : :fixnum := 2)
       blk-width:  (blk-width : :fixnum := 8)) => latent-depth-loop-receipt
  (latent-depth-loop-reset! ctx)
  (let lp ((iter 0))
    (when (and (fx> iter 0) (procedure? step-refine-fn))
      (step-refine-fn iter))
    (let* ((live-h (if (procedure? entropy-fn) (entropy-fn iter) 1600))
           (rec    (latent-depth-loop-step-gpu!
                     ctx x-buf-id live-h
                     total-cost: (fx+ total-cost (fx* iter step-cost))
                     step-cost: step-cost cur-acc: cur-acc
                     marg-gain: marg-gain blk-width: blk-width)))
      (if (and (fx= (latent-depth-loop-receipt-final-verdict-code rec) +latent-verdict-continue+)
               (fx< (fx+ iter 1) (latent-depth-loop-gpu-ctx-max-steps ctx)))
        (lp (fx+ iter 1))
        rec))))

;; Zero-ABI-break persistent high-water GPU scratch bank for `vocab-quotient-demon-gpu-eval!`
;; (eliminates 10 Metal `MTLBuffer` allocs + 10 frees per call; freed unconditionally on close!).
;; Bank layout: `#(w-cap h-cap kh-cap g-cap gh-cap bw bx bhid bot bov bsc bcmu bcrd bsur bind ot ov sc)`.
(def +vq-demon-scratch-banks+ (make-concurrent-table 16 eq? eq?-hash))

(def (%free-vq-scratch-bank! prog bnk) => :void
  (when (vector? bnk)
    (do ((i 5 (fx+ i 1))) ((fx>= i 15))
      (let ((bid (:- (vector-ref bnk i) :fixnum)))
        (when (fx>= bid 0)
          (gpu-prog-free-buf! prog bid)
          (vector-set! bnk i -1)))))
  (void))

(def (%ensure-vq-scratch-bank! (ctx : latent-depth-loop-gpu-ctx) prog
                               (w-len : :fixnum) (H : :fixnum) (K-hot : :fixnum) (G : :fixnum))
  (let* ((gh  (fxmax 1 (fx* G H)))
         (g1  (fxmax 1 G))
         (cur (concurrent-table-ref +vq-demon-scratch-banks+ ctx #f)))
    (if (and (vector? cur)
             (fx>= (:- (vector-ref cur 0) :fixnum) w-len)
             (fx>= (:- (vector-ref cur 1) :fixnum) H)
             (fx>= (:- (vector-ref cur 2) :fixnum) K-hot)
             (fx>= (:- (vector-ref cur 3) :fixnum) g1)
             (fx>= (:- (vector-ref cur 4) :fixnum) gh))
      cur
      (let* ((bnk (if (vector? cur)
                    cur
                    (let ((v (vector 0 0 0 0 0
                                     -1 -1 -1
                                     (gpu-prog-alloc-buf! prog 64 0)
                                     (gpu-prog-alloc-buf! prog 64 0)
                                     (gpu-prog-alloc-buf! prog 64 0)
                                     -1 -1 -1
                                     (gpu-prog-alloc-buf! prog 64 0)
                                     (make-u32vector 1 #xFFFFFFFF)
                                     (make-f32vector 1 0.0)
                                     (make-u32vector 1 0))))
                      (concurrent-table-set! +vq-demon-scratch-banks+ ctx v)
                      v)))
             (grow! (lambda (cap-i buf-i need)
                      (when (fx< (:- (vector-ref bnk cap-i) :fixnum) need)
                        (let ((old (:- (vector-ref bnk buf-i) :fixnum)))
                          (when (fx>= old 0) (gpu-prog-free-buf! prog old)))
                        (vector-set! bnk buf-i (gpu-prog-alloc-buf! prog (fxmax 64 (fx* need 4)) 0))
                        (vector-set! bnk cap-i need)))))
        (grow! 0 5 w-len)
        (grow! 1 6 H)
        (grow! 2 7 K-hot)
        (when (fx< (:- (vector-ref bnk 3) :fixnum) g1)
          (let ((old-r (:- (vector-ref bnk 12) :fixnum))
                (old-s (:- (vector-ref bnk 13) :fixnum)))
            (when (fx>= old-r 0) (gpu-prog-free-buf! prog old-r))
            (when (fx>= old-s 0) (gpu-prog-free-buf! prog old-s)))
          (vector-set! bnk 12 (gpu-prog-alloc-buf! prog (fxmax 64 (fx* g1 4)) 0))
          (vector-set! bnk 13 (gpu-prog-alloc-buf! prog (fxmax 64 (fx* g1 4)) 0))
          (vector-set! bnk 3 g1))
        (grow! 4 11 gh)
        bnk))))

;; Live GPU Maxwell's Demon Vocab-Quotient Gate (`mg_vq_hot_shortlist_argmax` +
;; `mg_vq_cold_cluster_demon_gate`): returns `(values best-hot-tok best-hot-val surv-cnt)`.
;; Uses a persistent high-water GPU scratch bank (`0` per-call Metal buffer allocs/frees).
(def (vocab-quotient-demon-gpu-eval!
       (ctx : latent-depth-loop-gpu-ctx)
       (w-f32 : :f32vector) (x-f32 : :f32vector) (hot-ids : :u32vector)
       (c-mu : :f32vector) (c-rad : :f32vector)
       (H : :fixnum) (K-hot : :fixnum) (G : :fixnum))
  (using (c ctx :- latent-depth-loop-gpu-ctx)
    (when (or (fx< c.pso-vq-hot 0) (fx< c.pso-vq-demon 0))
      (error "vocab-quotient-demon-gpu-eval!: missing vocab-quotient PSOs"))
    (let* ((wlen (f32vector-length w-f32))
           (bnk  (%ensure-vq-scratch-bank! ctx c.prog wlen H K-hot G))
           (bw   (:- (vector-ref bnk 5) :fixnum))
           (bx   (:- (vector-ref bnk 6) :fixnum))
           (bhid (:- (vector-ref bnk 7) :fixnum))
           (bot  (:- (vector-ref bnk 8) :fixnum))
           (bov  (:- (vector-ref bnk 9) :fixnum))
           (bsc  (:- (vector-ref bnk 10) :fixnum))
           (bcmu (:- (vector-ref bnk 11) :fixnum))
           (bcrd (:- (vector-ref bnk 12) :fixnum))
           (bsur (:- (vector-ref bnk 13) :fixnum))
           (bind (:- (vector-ref bnk 14) :fixnum))
           (ot   (:- (vector-ref bnk 15) :u32vector))
           (ov   (:- (vector-ref bnk 16) :f32vector))
           (sc   (:- (vector-ref bnk 17) :u32vector))
           (tape c.tape-u8))
      (gpu-prog-write-f32! c.prog bw 0 w-f32 wlen)
      (gpu-prog-write-f32! c.prog bx 0 x-f32 H)
      (gpu-prog-write-u32! c.prog bhid 0 hot-ids K-hot)
      (gpu-prog-write-f32! c.prog bcmu 0 c-mu (fx* G H))
      (gpu-prog-write-f32! c.prog bcrd 0 c-rad G)
      (pack-gpu-dispatch-256b!
        tape 0 +dev-disp-tg+ c.pso-vq-hot 1 1 1 128 1 1
        (list (list 0 (bitwise-ior +dev-buf-device+ bw))
              (list 1 (bitwise-ior +dev-buf-device+ bx))
              (list 2 (bitwise-ior +dev-buf-device+ bhid))
              (list 3 (bitwise-ior +dev-buf-device+ bot))
              (list 4 (bitwise-ior +dev-buf-device+ bov))
              (list 5 (bitwise-ior +dev-buf-device+ bsc)))
        (list (list 6 K-hot) (list 7 H)))
      (pack-gpu-dispatch-256b!
        tape 1 +dev-disp-tg+ c.pso-vq-demon 1 1 1 128 1 1
        (list (list 0 (bitwise-ior +dev-buf-device+ bcmu))
              (list 1 (bitwise-ior +dev-buf-device+ bcrd))
              (list 2 (bitwise-ior +dev-buf-device+ bx))
              (list 3 (bitwise-ior +dev-buf-device+ bov))
              (list 4 (bitwise-ior +dev-buf-device+ bsur))
              (list 5 (bitwise-ior +dev-buf-device+ bsc))
              (list 6 (bitwise-ior +dev-buf-device+ bind)))
        (list (list 7 G) (list 8 H)))
      (let* ((tk (gpu-prog-submit-tape! c.prog tape 2))
             (_w (when (fx>= tk 0) (gpu-prog-wait-ticket! c.prog tk))))
        (gpu-prog-release-tickets! c.prog)
        (gpu-prog-read-u32! c.prog bot 0 ot 1)
        (gpu-prog-read-f32! c.prog bov 0 ov 1)
        (gpu-prog-read-u32! c.prog bsc 0 sc 1))
      (let* ((raw-tok (u32vector-ref ot 0))
             (tok-id  (if (fx>= raw-tok #x80000000) -1 raw-tok)))
        (values tok-id (f32vector-ref ov 0) (u32vector-ref sc 0))))))

(def (latent-depth-loop-close! (ctx : latent-depth-loop-gpu-ctx)) => :void
  (using (c ctx :- latent-depth-loop-gpu-ctx)
    (unless c.closed?
      (set! c.closed? #t)
      (let ((bnk (concurrent-table-ref +vq-demon-scratch-banks+ ctx #f)))
        (when (vector? bnk)
          (%free-vq-scratch-bank! c.prog bnk)
          (concurrent-table-delete! +vq-demon-scratch-banks+ ctx)))
      (for-each (lambda (bid) (when (fx>= bid 0) (gpu-prog-free-buf! c.prog bid)))
                (list c.b-tap-ring c.b-metrics c.b-bellman c.b-verdict c.b-indir))))
  (void))

(def (latent-depth-loop-stats (ctx : latent-depth-loop-gpu-ctx)) => :list
  (using (c ctx :- latent-depth-loop-gpu-ctx)
    (list (cons 'total-steps c.total-steps)
          (cons 'mcone-bifurcs c.mcone-bifurcs)
          (cons 'dflash-exits c.dflash-exits)
          (cons 'sphere-fallbacks c.sphere-fallbacks)
          (cons 'rms-anchor c.rms-anchor)
          (cons 'closed? c.closed?))))

(def LatentDepthLoopFeatureExports
  (.o (feature := 'wavefront-latent-depth-loop)
      (LatentDepthLoopProto. := LatentDepthLoopProto.)
      (attach! := latent-depth-loop-attach!)
      (step-gpu! := latent-depth-loop-step-gpu!)
      (run-until-exit! := latent-depth-loop-run-until-exit!)
      (vocab-quotient-demon-gpu-eval! := vocab-quotient-demon-gpu-eval!)
      (close! := latent-depth-loop-close!)
      (stats := latent-depth-loop-stats)))

(def (EnableLatentDepthLoopFeature (inherited :~ object?))
  (.o (:: self inherited)
      (latent-depth-loop := LatentDepthLoopFeatureExports)))
