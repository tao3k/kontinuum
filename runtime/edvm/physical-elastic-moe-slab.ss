;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Physical Elastic MoE Tri-Backend 256B Layer Tape Packing, Lock-Free SMP
;;; Read-Only Group Execution, and Single/Batched Expert Dispatch (< 400 LOC).
;;; Re-exports `elastic-slab-kernels`, `physical-elastic-moe-exact-window`, and
;;; `physical-elastic-moe-prepack-refine` for 100% caller compatibility.

(import (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 matvec-offset-f32! matvec-offset-batch-f32!)
        "./intent-moe-residency.ss"
        "./elastic-slab-kernels.ss"
        "./physical-elastic-moe-exact-window.ss"
        "./physical-elastic-moe-prepack-refine.ss")

(export
  (import: "./elastic-slab-kernels.ss")
  (import: "./physical-elastic-moe-exact-window.ss")
  (import: "./physical-elastic-moe-prepack-refine.ss")
  physical-elastic-moe-plan-gpu-dispatch
  physical-elastic-moe-pack-gpu-dispatch-256b!
  physical-elastic-moe-pack-layer-tape-256b!
  physical-elastic-moe-classify-group-path
  physical-elastic-moe-classify-group-path-fast
  physical-elastic-moe-pin-exact-hit!
  physical-elastic-moe-admit-and-pin-exact!
  physical-elastic-moe-unpin-exact-slot!
  physical-elastic-moe-exec-exact-weights-group!
  physical-elastic-moe-exec-readonly-group!
  physical-elastic-moe-record-group-exec!
  physical-elastic-moe-exec-expert!
  physical-elastic-moe-exec-expert-batch!
  physical-elastic-moe-store-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def (physical-elastic-moe-plan-gpu-dispatch (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                             (layer : :fixnum) (eid : :fixnum)
                                             (backend : :symbol) (grammar-constrained? : :boolean)
                                             group-size: (group-size 1))
  => elastic-gpu-dispatch-plan
  (let* ((sl     (physical-elastic-moe-slab-ref store layer eid))
         (bslot  (intent-moe-slot-ref bank layer eid))
         (tier   (if bslot (intent-moe-slot-tier bslot) 'cold-unloaded))
         (exact? (intent-moe-bank-exact-lossless? bank)))
    (using (st store :- physical-elastic-moe-store)
      (if (not sl)
        (elastic-slab-plan-gpu-dispatch backend tier st.moed st.hdim 0 exact? grammar-constrained? #f group-size: group-size)
        (using (s sl :- physical-expert-slab)
          (let* ((q2-ok? (if (or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
                           (and (q2-eora-matrix? s.q2-gate) (q2-eora-matrix? s.q2-up) (q2-eora-matrix? s.q2-down)
                                (verify-q2-eora-matrix-seal? s.q2-gate) (verify-q2-eora-matrix-seal? s.q2-up)
                                (verify-q2-eora-matrix-seal? s.q2-down)) #t))
                 (rk     (if (q2-eora-matrix? s.q2-gate) (q2-eora-matrix-rank s.q2-gate) 0)))
            (elastic-slab-plan-gpu-dispatch backend tier st.moed st.hdim rk exact? grammar-constrained?
                                            (and s.seal-valid? q2-ok?) group-size: group-size)))))))

(def (physical-elastic-moe-pack-gpu-dispatch-256b!
       (store : physical-elastic-moe-store) (bank : intent-moe-bank) (layer : :fixnum) (eid : :fixnum)
       (backend : :symbol) (grammar-constrained? : :boolean) (tape : :u8vector) (rec-idx : :fixnum)
       (pso-main : :fixnum) (pso-eora : :fixnum) (buf-weights : :fixnum) (buf-x : :fixnum)
       (buf-out : :fixnum) (buf-eora-u : :fixnum) (buf-eora-v : :fixnum) group-size: (group-size 1)) => :fixnum
  (let ((plan (physical-elastic-moe-plan-gpu-dispatch store bank layer eid backend grammar-constrained? group-size: group-size)))
    (elastic-slab-pack-gpu-dispatch-256b! plan tape rec-idx pso-main pso-eora buf-weights buf-x buf-out buf-eora-u buf-eora-v layer: layer eid: eid)))

(def (physical-elastic-moe-pack-layer-tape-256b!
       (store : physical-elastic-moe-store) (bank : intent-moe-bank) (layer : :fixnum) (chosen-eids : :list)
       (backend : :symbol) (grammar-constrained? : :boolean) (tape : :u8vector) (base-rec-idx : :fixnum)
       (max-records : :fixnum) (pso-main : :fixnum) (pso-eora : :fixnum) (buf-weights-fn : :procedure)
       (buf-x : :fixnum) (buf-out : :fixnum) (buf-eora-u-fn : :procedure) (buf-eora-v-fn : :procedure)
       group-sizes: (group-sizes #f)) => elastic-layer-moe-tape-receipt
  (let ((plans (cond
                 ((not (list? group-sizes))
                  (map (lambda (eid) (physical-elastic-moe-plan-gpu-dispatch store bank layer eid backend grammar-constrained? group-size: 1)) chosen-eids))
                 ((fx= (length group-sizes) (length chosen-eids))
                  (map (lambda (eid gs) (physical-elastic-moe-plan-gpu-dispatch store bank layer eid backend grammar-constrained? group-size: gs)) chosen-eids group-sizes))
                 (else '()))))
    (elastic-slab-pack-layer-moe-tape-256b! backend layer chosen-eids plans tape base-rec-idx max-records
                                            pso-main pso-eora buf-weights-fn buf-x buf-out buf-eora-u-fn buf-eora-v-fn)))

(def (%exec-exact-f32-expert-batch! (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
                                    (xbs-vec : :vector) (gate-bs : :vector) (up-bs : :vector)
                                    (act-bs : :vector) (outs-vec : :vector) (m : :fixnum)
                                    (hdim : :fixnum) (moed : :fixnum) (act-fn : :procedure)
                                    (opt-cell #f)) => :void
  (if (##fx= m 1)
    (let ((xb (##vector-ref xbs-vec 0))
          (gb (##vector-ref gate-bs 0))
          (ub (##vector-ref up-bs   0))
          (ab (##vector-ref act-bs  0))
          (ob (##vector-ref outs-vec 0)))
      (matvec-offset-f32! wg 0 xb gb moed hdim)
      (matvec-offset-f32! wu 0 xb ub moed hdim)
      (act-fn gb ub ab moed)
      (matvec-offset-f32! wd 0 ab ob hdim moed))
    (let ((cell (if (and (f64vector? opt-cell) (##fx>= (##f64vector-length opt-cell) 12))
                  opt-cell
                  (make-f64vector 12 0.0))))
      (matvec-offset-batch-f32! wg 0 xbs-vec gate-bs m moed hdim cell)
      (matvec-offset-batch-f32! wu 0 xbs-vec up-bs   m moed hdim cell)
      (let jlp ((j 0))
        (when (##fx< j m)
          (act-fn (##vector-ref gate-bs j) (##vector-ref up-bs j) (##vector-ref act-bs j) moed)
          (jlp (##fx+ j 1))))
      (matvec-offset-batch-f32! wd 0 act-bs outs-vec m hdim moed cell)))
  (void))

(def (%exec-exact-f32-expert! (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
                              (xb : :f32vector) (gate-b : :f32vector) (up-b : :f32vector)
                              (act-b : :f32vector) (tmp-o : :f32vector)
                              (hdim : :fixnum) (moed : :fixnum) (act-fn : :procedure)) => :void
  (matvec-offset-f32! wg 0 xb gate-b moed hdim)
  (matvec-offset-f32! wu 0 xb up-b   moed hdim)
  (act-fn gate-b up-b act-b moed)
  (matvec-offset-f32! wd 0 act-b tmp-o hdim moed)
  (void))

(def (%slab-select-verified-path (bank : intent-moe-bank) (sl : physical-expert-slab)
                                 (layer : :fixnum) (eid : :fixnum) (grammar-constrained? : :boolean)) => :symbol
  (let* ((bslot (intent-moe-slot-ref bank layer eid))
         (tier  (if bslot (intent-moe-slot-tier bslot) 'cold-unloaded)))
    (using (s sl :- physical-expert-slab)
      (let ((q2-ok? (if (or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
                      (and (q2-eora-matrix? s.q2-gate) (q2-eora-matrix? s.q2-up) (q2-eora-matrix? s.q2-down)
                           (verify-q2-eora-matrix-seal? s.q2-gate) (verify-q2-eora-matrix-seal? s.q2-up)
                           (verify-q2-eora-matrix-seal? s.q2-down)) #t)))
        (elastic-slab-select-exec-path tier (intent-moe-bank-exact-lossless? bank)
                                       grammar-constrained? (and s.seal-valid? q2-ok?))))))

(def (physical-elastic-moe-classify-group-path (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                               (layer : :fixnum) (eid : :fixnum)
                                               (grammar-constrained? : :boolean))
  (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
    (if (not sl)
      (values 'fail-closed #f #f)
      (let ((path (%slab-select-verified-path bank sl layer eid grammar-constrained?)))
        (values path sl
                (or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm)
                    (and (eq? path 'exact-fp32)
                         (f32vector? (physical-expert-slab-hot-gate sl))
                         (f32vector? (physical-expert-slab-hot-up sl))
                         (f32vector? (physical-expert-slab-hot-down sl)))))))))

;; Fast O(1) main-thread structural classifier (defers Q2 byte-seal hashing into
;; parallel SMP workers via `physical-elastic-moe-exec-readonly-group! verify-seals?: #t`).
(def (physical-elastic-moe-classify-group-path-fast (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                                    (layer : :fixnum) (eid : :fixnum)
                                                    (grammar-constrained? : :boolean))
  (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
    (if (not sl)
      (values 'fail-closed #f #f)
      (let* ((bslot (intent-moe-slot-ref bank layer eid))
             (tier  (if bslot (intent-moe-slot-tier bslot) 'cold-unloaded)))
        (using (s sl :- physical-expert-slab)
          (let* ((q2-present? (if (or (eq? tier 'q2-eora) (eq? tier 'q2-warm))
                                (and (q2-eora-matrix? s.q2-gate) (q2-eora-matrix? s.q2-up) (q2-eora-matrix? s.q2-down))
                                #t))
                 (path (elastic-slab-select-exec-path tier (intent-moe-bank-exact-lossless? bank)
                                                      grammar-constrained? (and s.seal-valid? q2-present?))))
            (values path sl
                    (or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm)
                        (and (eq? path 'exact-fp32)
                             (f32vector? s.hot-gate) (f32vector? s.hot-up) (f32vector? s.hot-down))))))))))

(def (physical-elastic-moe-pin-exact-hit! (store : physical-elastic-moe-store)
                                          (sl : physical-expert-slab) (m : :fixnum))
  (let ((hit (physical-elastic-exact-window-lookup store sl)))
    (if (exact-window-slot? hit)
      (using (st store :- physical-elastic-moe-store)
        (using (w hit :- exact-window-slot)
          (when (fx> m 1) (set! st.exact-window-hits (fx+ st.exact-window-hits (fx- m 1))))
          (set! w.pin-count (fx+ w.pin-count 1))
          hit))
      #f)))

(def (physical-elastic-moe-admit-and-pin-exact! (store : physical-elastic-moe-store)
                                                (sl : physical-expert-slab)
                                                (layer : :fixnum) (eid : :fixnum) (m : :fixnum))
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (if (fx<= st.exact-window-cap 0)
        #f
        (let* ((cand-freq (fx+ s.exact-access-count m))
               (vic (physical-elastic-exact-window-select-victim
                      store cand-freq cur-layer: layer allow-stale-layer?: #t stale-tie-only?: #t)))
          (if (not (exact-window-slot? vic))
            #f
            (begin
              (set! st.exact-window-misses (fx+ st.exact-window-misses 1))
              (when (fx> m 1) (set! st.exact-window-hits (fx+ st.exact-window-hits (fx- m 1))))
              (set! s.exact-access-count cand-freq)
              (using (v vic :- exact-window-slot)
                (set! v.valid? #f)
                (unless (physical-elastic-read-cold-into! store sl v.gate v.up v.down)
                  (physical-elastic-moe-exact-window-invalidate! store layer eid)
                  (error "physical-elastic-moe-admit-and-pin-exact!: cold direct-ring seal failure" layer eid))
                (set! st.exact-window-tick (fx+ st.exact-window-tick 1))
                (set! v.layer s.layer) (set! v.eid s.eid) (set! v.generation s.generation)
                (set! v.seal-u64 s.cold-seal-u64) (set! v.lru-tick st.exact-window-tick)
                (set! v.access-count cand-freq) (set! v.pin-count 1) (set! v.valid? #t)
                vic))))))))

(def (physical-elastic-moe-unpin-exact-slot! ws) => :void
  (when (exact-window-slot? ws)
    (using (w ws :- exact-window-slot)
      (when (fx> w.pin-count 0) (set! w.pin-count (fx- w.pin-count 1)))))
  (void))

(def (physical-elastic-moe-exec-exact-weights-group! (store : physical-elastic-moe-store)
                                                     (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
                                                     (xbs-vec : :vector) (gate-bs : :vector)
                                                     (up-bs : :vector) (act-bs : :vector)
                                                     (outs-vec : :vector) (m : :fixnum)
                                                     (act-fn : :procedure)
                                                     (opt-cell #f)) => :void
  (using (st store :- physical-elastic-moe-store)
    (%exec-exact-f32-expert-batch! wg wu wd xbs-vec gate-bs up-bs act-bs outs-vec m st.hdim st.moed act-fn opt-cell))
  (void))

(def (physical-elastic-moe-exec-readonly-group! (store : physical-elastic-moe-store)
                                                (sl : physical-expert-slab) (path : :symbol)
                                                (xbs-vec : :vector) (gate-bs : :vector)
                                                (up-bs : :vector) (act-bs : :vector)
                                                (outs-vec : :vector) (m : :fixnum)
                                                (act-fn : :procedure) (scratch-vx : :f32vector)
                                                verify-seals?: (verify-seals? #f)
                                                opt-cell: (opt-cell #f)
                                                opt-seal-u32: (opt-seal-u32 #f)) => :void
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (if (or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm))
        (begin
          (when verify-seals?
            (unless (and (q2-eora-matrix? s.q2-gate) (q2-eora-matrix? s.q2-up) (q2-eora-matrix? s.q2-down)
                         (verify-q2-eora-matrix-seal? s.q2-gate opt-seal-u32)
                         (verify-q2-eora-matrix-seal? s.q2-up   opt-seal-u32)
                         (verify-q2-eora-matrix-seal? s.q2-down opt-seal-u32))
              (error "physical-elastic-moe-exec-readonly-group!: fail-closed seal violation" s.layer s.eid)))
          (q2-eora-matvec-batch-f32! s.q2-gate xbs-vec gate-bs m scratch-vx opt-cell)
          (q2-eora-matvec-batch-f32! s.q2-up   xbs-vec up-bs   m scratch-vx opt-cell)
          (let jlp ((j 0))
            (when (##fx< j m)
              (act-fn (##vector-ref gate-bs j) (##vector-ref up-bs j) (##vector-ref act-bs j) st.moed)
              (jlp (##fx+ j 1))))
          (q2-eora-matvec-batch-f32! s.q2-down act-bs outs-vec m scratch-vx opt-cell))
        (%exec-exact-f32-expert-batch! s.hot-gate s.hot-up s.hot-down
                                       xbs-vec gate-bs up-bs act-bs outs-vec m st.hdim st.moed act-fn opt-cell))))
  (void))

(def (physical-elastic-moe-record-group-exec! (store : physical-elastic-moe-store)
                                              (path : :symbol) (m : :fixnum)) => :void
  (using (st store :- physical-elastic-moe-store)
    (cond
      ((eq? path 'fused-q2-eora)
       (set! st.fused-q2-eora-execs (fx+ st.fused-q2-eora-execs m)) (elastic-slab-record-telemetry! 2 m))
      ((eq? path 'fused-q2-warm)
       (set! st.fused-q2-warm-execs (fx+ st.fused-q2-warm-execs m)) (elastic-slab-record-telemetry! 3 m))
      ((eq? path 'exact-fp32)
       (set! st.exact-fp32-execs (fx+ st.exact-fp32-execs m)) (elastic-slab-record-telemetry! 4 m))))
  (void))

(def (%resolve-exact-f32-weights! (store : physical-elastic-moe-store) (sl : physical-expert-slab)
                                  (layer : :fixnum) (eid : :fixnum) (m : :fixnum))
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (if (and (f32vector? s.hot-gate) (f32vector? s.hot-up) (f32vector? s.hot-down))
        (values s.hot-gate s.hot-up s.hot-down)
        (let ((hit (physical-elastic-exact-window-lookup store sl)))
          (if (exact-window-slot? hit)
            (begin
              (when (fx> m 1) (set! st.exact-window-hits (fx+ st.exact-window-hits (fx- m 1))))
              (using (w hit :- exact-window-slot) (values w.gate w.up w.down)))
            (begin
              (set! st.exact-window-misses (fx+ st.exact-window-misses 1))
              (when (fx> m 1) (set! st.exact-window-hits (fx+ st.exact-window-hits (fx- m 1))))
              (set! s.exact-access-count (fx+ s.exact-access-count m))
              (let ((vic (and (fx> st.exact-window-cap 0)
                              (physical-elastic-exact-window-select-victim store s.exact-access-count))))
                (if (exact-window-slot? vic)
                  (using (v vic :- exact-window-slot)
                    (set! v.valid? #f)
                    (unless (physical-elastic-read-cold-into! store sl v.gate v.up v.down)
                      (physical-elastic-moe-exact-window-invalidate! store layer eid)
                      (error "physical-elastic-moe-exec-expert!: cold direct-ring seal failure" layer eid))
                    (set! st.exact-window-tick (fx+ st.exact-window-tick 1))
                    (set! v.layer s.layer) (set! v.eid s.eid) (set! v.generation s.generation)
                    (set! v.seal-u64 s.cold-seal-u64) (set! v.lru-tick st.exact-window-tick)
                    (set! v.access-count s.exact-access-count) (set! v.valid? #t)
                    (values v.gate v.up v.down))
                  (begin
                    (unless (physical-elastic-read-cold-into! store sl st.scratch-exact-gate st.scratch-exact-up st.scratch-exact-down)
                      (error "physical-elastic-moe-exec-expert!: cold direct-ring seal failure" layer eid))
                    (values st.scratch-exact-gate st.scratch-exact-up st.scratch-exact-down)))))))))))

(def (physical-elastic-moe-exec-expert! (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                        (layer : :fixnum) (eid : :fixnum)
                                        (xb : :f32vector) (gate-b : :f32vector) (up-b : :f32vector)
                                        (act-b : :f32vector) (tmp-o : :f32vector)
                                        (act-fn : :procedure) (grammar-constrained? : :boolean)) => :symbol
  (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
    (if (not sl) 'fail-closed
      (using (st store :- physical-elastic-moe-store)
        (using (s sl :- physical-expert-slab)
          (let ((path (%slab-select-verified-path bank sl layer eid grammar-constrained?)))
            (cond
              ((eq? path 'fail-closed)
               (set! st.seal-rejects (fx+ st.seal-rejects 1)) (elastic-slab-record-telemetry! 6 1)
               (error "physical-elastic-moe-exec-expert!: fail-closed seal violation" layer eid))
              ((or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm))
               (let* ((rk (fxmax (q2-eora-matrix-rank s.q2-gate)
                                 (fxmax (q2-eora-matrix-rank s.q2-up) (q2-eora-matrix-rank s.q2-down))))
                      (vx (if (fx> rk (f32vector-length st.scratch-vx))
                            (make-f32vector rk 0.0) st.scratch-vx)))
                 (q2-eora-matvec-f32! s.q2-gate xb gate-b vx)
                 (q2-eora-matvec-f32! s.q2-up   xb up-b   vx)
                 (act-fn gate-b up-b act-b st.moed)
                 (q2-eora-matvec-f32! s.q2-down act-b tmp-o vx))
               (physical-elastic-moe-record-group-exec! store path 1) path)
              (else
               (physical-elastic-moe-record-group-exec! store 'exact-fp32 1)
               (let-values (((wg wu wd) (%resolve-exact-f32-weights! store sl layer eid 1)))
                 (%exec-exact-f32-expert! wg wu wd xb gate-b up-b act-b tmp-o st.hdim st.moed act-fn))
               'exact-fp32))))))))

(def (physical-elastic-moe-exec-expert-batch! (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                              (layer : :fixnum) (eid : :fixnum)
                                              (xbs-vec : :vector) (gate-bs : :vector) (up-bs : :vector)
                                              (act-bs : :vector) (outs-vec : :vector) (m : :fixnum)
                                              (act-fn : :procedure) (grammar-constrained? : :boolean)
                                              scratch-vx: (svx-opt #f)) => :symbol
  (cond
    ((fx<= m 0) 'empty)
    ((fx= m 1)
     (physical-elastic-moe-exec-expert! store bank layer eid (vector-ref xbs-vec 0) (vector-ref gate-bs 0)
                                        (vector-ref up-bs 0) (vector-ref act-bs 0) (vector-ref outs-vec 0)
                                        act-fn grammar-constrained?))
    (else
     (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
       (if (not sl) 'fail-closed
         (using (st store :- physical-elastic-moe-store)
           (let ((path (%slab-select-verified-path bank sl layer eid grammar-constrained?)))
             (cond
               ((eq? path 'fail-closed)
                (set! st.seal-rejects (fx+ st.seal-rejects 1)) (elastic-slab-record-telemetry! 6 1)
                (error "physical-elastic-moe-exec-expert-batch!: fail-closed seal violation" layer eid))
               ((or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm))
                (physical-elastic-moe-exec-readonly-group!
                  store sl path xbs-vec gate-bs up-bs act-bs outs-vec m act-fn
                  (if (f32vector? svx-opt) svx-opt st.scratch-vx))
                (physical-elastic-moe-record-group-exec! store path m) path)
               (else
                (physical-elastic-moe-record-group-exec! store 'exact-fp32 m)
                (let-values (((wg wu wd) (%resolve-exact-f32-weights! store sl layer eid m)))
                  (%exec-exact-f32-expert-batch! wg wu wd xbs-vec gate-bs up-bs act-bs outs-vec
                                                 m st.hdim st.moed act-fn))
                'exact-fp32)))))))))

(def (physical-elastic-moe-store-stats (store : physical-elastic-moe-store)) => :list
  (using (st store :- physical-elastic-moe-store)
    (list (cons 'live-physical-bytes (physical-elastic-moe-store-live-bytes store))
          (cons 'exact-window-live-bytes (physical-elastic-moe-exact-window-live-bytes store))
          (cons 'exact-window-cap st.exact-window-cap) (cons 'exact-window-hits st.exact-window-hits)
          (cons 'exact-window-misses st.exact-window-misses)
          (cons 'exact-window-invalidations st.exact-window-invalidations)
          (cons 'exact-window-prefetches st.exact-window-prefetches)
          (cons 'async-stage-cap st.async-stage-cap)
          (cons 'async-lookahead-launches st.async-lookahead-launches)
          (cons 'async-worker-spawns st.async-worker-spawns)
          (cons 'async-lookahead-cost-skips st.async-lookahead-cost-skips)
          (cons 'async-lookahead-commits st.async-lookahead-commits)
          (cons 'async-lookahead-stale-drops st.async-lookahead-stale-drops)
          (cons 'async-lookahead-seal-drops st.async-lookahead-seal-drops)
          (cons 'prepack-builds st.prepack-builds) (cons 'prepack-hits st.prepack-hits)
          (cons 'prepack-stale-drops st.prepack-stale-drops)
          (cons 'ring-cap-bytes st.ring-cap-bytes) (cons 'backing-size st.backing-size)
          (cons 'q2-packs st.q2-packs) (cons 'eora-fits st.eora-fits) (cons 'hot-drops st.hot-drops)
          (cons 'eora-drops st.eora-drops) (cons 'cold-drops st.cold-drops)
          (cons 'cold-direct-reads st.cold-direct-reads) (cons 'cold-ring-chunks st.cold-ring-chunks)
          (cons 'fused-q2-eora-execs st.fused-q2-eora-execs) (cons 'fused-q2-warm-execs st.fused-q2-warm-execs)
          (cons 'exact-fp32-execs st.exact-fp32-execs) (cons 'seal-rejects st.seal-rejects)
          (cons 'physical-bytes-freed st.physical-bytes-freed) (cons 'pending-refinements (length st.refinement-queue))
          (cons 'refinements-enqueued st.refinements-enqueued) (cons 'refinements-installed st.refinements-installed)
          (cons 'refinements-stale-rejected st.refinements-stale-rejected))))
