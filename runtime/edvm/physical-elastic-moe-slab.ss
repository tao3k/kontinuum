;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Physical Elastic Multi-Precision MoE Weight Binding, Incremental Sealed
;;; Sidecar Pre-Packing (O(1) Foreground Yield), Generation-Guarded Deferred
;;; EoRA Refinement, Lock-Free SMP Read-Only Group Execution, and Batched 256B
;;; Layer Tape Packing. Pure Gerbil Scheme.

(import (only-in :tao3k/kontinuum/std/ops/tensor-ops matvec-offset-f32!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name host-thread-join! host-thread-current
                 hermetic-virtual-thread?)
        "./intent-moe-residency.ss"
        "./elastic-slab-kernels.ss"
        "./physical-elastic-moe-backing.ss")

(export
  (import: "./elastic-slab-kernels.ss")
  (import: "./physical-elastic-moe-backing.ss")
  physical-elastic-moe-bind-model-weights!
  physical-elastic-moe-prewave-prepack-budget
  physical-elastic-moe-prepack-slot!
  physical-elastic-moe-step-prewave-prepacks!
  physical-elastic-moe-prepack-all-hot!
  physical-elastic-moe-prewave-refinement-budget
  physical-elastic-moe-pending-refinements
  physical-elastic-moe-step-refinement!
  physical-elastic-moe-step-prewave-refinements!
  physical-elastic-moe-drain-refinements!
  physical-elastic-moe-transition-slot!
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

(def (%copy-f32-slice (src : :f32vector) (off : :fixnum) (len : :fixnum)) => :f32vector
  (let ((dst (make-f32vector len 0.0))) (subf32vector-move! src off (fx+ off len) dst 0) dst))

(def (physical-elastic-moe-bind-model-weights! (store : physical-elastic-moe-store) (bank : intent-moe-bank)
                                               (layers-vec : :vector) (get-wg-fn : :procedure)
                                               (get-wu-fn : :procedure) (get-wd-fn : :procedure))
  => physical-elastic-moe-store
  (using (st store :- physical-elastic-moe-store)
    (let ((n1 (fx* st.moed st.hdim)) (n3 (fx* st.hdim st.moed)))
      (let llp ((l 0))
        (when (fx< l st.n-layers)
          (let* ((lw (vector-ref layers-vec l)) (wg (get-wg-fn lw)) (wu (get-wu-fn lw)) (wd (get-wd-fn lw)))
            (unless (and (fx= (f32vector-length wg) (fx* st.n-experts n1))
                         (fx= (f32vector-length wu) (fx* st.n-experts n1))
                         (fx= (f32vector-length wd) (fx* st.n-experts n3)))
              (error "physical-elastic-moe-bind-model-weights!: expert tensor dimension mismatch"
                     l (f32vector-length wg) (fx* st.n-experts n1)))
            (let elp ((e 0))
              (when (fx< e st.n-experts)
                (let* ((sl (physical-elastic-moe-slab-ref store l e))
                       (bs (intent-moe-slot-ref bank l e))
                       (ti (if bs (intent-moe-slot-tier bs) 'cold-unloaded))
                       (eg (%copy-f32-slice wg (fx* e n1) n1))
                       (eu (%copy-f32-slice wu (fx* e n1) n1))
                       (ed (%copy-f32-slice wd (fx* e n3) n3)))
                  (physical-elastic-write-cold-backing! store sl eg eu ed)
                  (physical-elastic-clear-slab-prepack! sl)
                  (set! (physical-expert-slab-tier sl) ti)
                  (set! (physical-expert-slab-generation sl) (fx+ (physical-expert-slab-generation sl) 1))
                  (set! (physical-expert-slab-exact-access-count sl) 0)
                  (if (or (eq? ti 'base-core) (eq? ti 'hot-resident))
                    (begin (set! (physical-expert-slab-hot-gate sl) eg)
                           (set! (physical-expert-slab-hot-up sl) eu) (set! (physical-expert-slab-hot-down sl) ed))
                    (begin (set! (physical-expert-slab-hot-gate sl) #f)
                           (set! (physical-expert-slab-hot-up sl) #f) (set! (physical-expert-slab-hot-down sl) #f))))
                (elp (fx+ e 1)))))
          (llp (fx+ l 1))))
      (physical-elastic-moe-exact-window-invalidate! store -1 -1)
      (set! (intent-moe-bank-physical-slab-store bank) store)
      (set! (intent-moe-bank-slab-transition-fn bank)
            (lambda (l e ot nt) (physical-elastic-moe-transition-slot! store l e ot nt)))
      (set! (intent-moe-bank-slab-prewave-refine-fn bank)
            (lambda (regime)
              (physical-elastic-moe-step-prewave-refinements! store regime)
              (physical-elastic-moe-step-prewave-prepacks! store regime)))))
  store)

;; ── Incremental Sealed Sidecar Pre-Packing (O(1) Browser-Burst Yield) ────────

(def (physical-elastic-moe-prewave-prepack-budget (regime : :symbol)) => :fixnum
  (if (eq? regime 'nominal) 4 0))

(def (physical-elastic-moe-prepack-slot! (store : physical-elastic-moe-store)
                                         (layer : :fixnum) (eid : :fixnum)) => :symbol
  (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
    (if (not sl) 'skipped
      (using (st store :- physical-elastic-moe-store)
        (using (s sl :- physical-expert-slab)
          (cond
            ((or (not (eq? s.tier 'hot-resident))
                 (not (f32vector? s.hot-gate))
                 (not (f32vector? s.hot-up))
                 (not (f32vector? s.hot-down)))
             'skipped)
            ((physical-elastic-slab-prepack-valid? sl s.generation)
             'already-fresh)
            (else
             (set! s.prepack-q2-gate (pack-matrix-q2-0-emmu s.hot-gate 0 st.moed st.hdim))
             (set! s.prepack-q2-up   (pack-matrix-q2-0-emmu s.hot-up   0 st.moed st.hdim))
             (set! s.prepack-q2-down (pack-matrix-q2-0-emmu s.hot-down 0 st.hdim st.moed))
             (set! s.prepack-gen s.generation)
             (set! st.prepack-builds (fx+ st.prepack-builds 1))
             (set! st.q2-packs (fx+ st.q2-packs 3))
             (elastic-slab-record-telemetry! 0 3)
             'built)))))))

(def (physical-elastic-moe-step-prewave-prepacks! (store : physical-elastic-moe-store)
                                                  (regime : :symbol)) => :fixnum
  (let ((budget (physical-elastic-moe-prewave-prepack-budget regime)))
    (if (fx<= budget 0) 0
      (using (st store :- physical-elastic-moe-store)
        (let ((tot (fx* st.n-layers st.n-experts)))
          (let lp ((scanned 0) (built 0))
            (if (or (fx>= scanned tot) (fx>= built budget))
              built
              (let* ((idx (fxmodulo st.prepack-cursor tot))
                     (l   (fxquotient idx st.n-experts))
                     (e   (fxmodulo idx st.n-experts)))
                (set! st.prepack-cursor (fxmodulo (fx+ idx 1) tot))
                (if (eq? (physical-elastic-moe-prepack-slot! store l e) 'built)
                  (lp (fx+ scanned 1) (fx+ built 1))
                  (lp (fx+ scanned 1) built))))))))))

(def (physical-elastic-moe-prepack-all-hot! (store : physical-elastic-moe-store)
                                            workers: (workers 0)) => :fixnum
  (using (st store :- physical-elastic-moe-store)
    (let* ((eligible
            (let llp ((l 0) (acc '()))
              (if (fx>= l st.n-layers) (list->vector (reverse acc))
                (let elp ((e 0) (a acc))
                  (if (fx>= e st.n-experts) (llp (fx+ l 1) a)
                    (let ((sl (physical-elastic-moe-slab-ref store l e)))
                      (if (and sl
                               (eq? (physical-expert-slab-tier sl) 'hot-resident)
                               (f32vector? (physical-expert-slab-hot-gate sl))
                               (f32vector? (physical-expert-slab-hot-up sl))
                               (f32vector? (physical-expert-slab-hot-down sl))
                               (not (physical-elastic-slab-prepack-valid?
                                      sl (physical-expert-slab-generation sl))))
                        (elp (fx+ e 1) (cons sl a))
                        (elp (fx+ e 1) a))))))))
           (nj    (vector-length eligible))
           (eff-w (cond
                    ((or (fx<= nj 1) (hermetic-virtual-thread? (host-thread-current))) 1)
                    ((fx> workers 0) (fxmin workers nj))
                    ((and (fx>= nj 4) (fx>= (fx* st.moed st.hdim) 16384)) (fxmin 4 nj))
                    (else 1))))
      (cond
        ((fx= nj 0) 0)
        ((fx<= eff-w 1)
         (let lp ((i 0))
           (when (fx< i nj)
             (let ((sl (vector-ref eligible i)))
               (using (s sl :- physical-expert-slab)
                 (set! s.prepack-q2-gate (pack-matrix-q2-0-emmu s.hot-gate 0 st.moed st.hdim))
                 (set! s.prepack-q2-up   (pack-matrix-q2-0-emmu s.hot-up   0 st.moed st.hdim))
                 (set! s.prepack-q2-down (pack-matrix-q2-0-emmu s.hot-down 0 st.hdim st.moed))
                 (set! s.prepack-gen s.generation)))
             (lp (fx+ i 1))))
         (set! st.prepack-builds (fx+ st.prepack-builds nj))
         (set! st.q2-packs (fx+ st.q2-packs (fx* nj 3)))
         (elastic-slab-record-telemetry! 0 (fx* nj 3))
         nj)
        (else
         (let ((ths (make-vector eff-w #f)))
           (let slp ((w 0))
             (when (fx< w eff-w)
               (let ((wid w))
                 (vector-set! ths wid
                   (host-thread-spawn/name 'edvm-prepack-worker
                     (lambda ()
                       (let wlp ((idx wid))
                         (when (fx< idx nj)
                           (let ((sl (vector-ref eligible idx)))
                             (using (s sl :- physical-expert-slab)
                               (set! s.prepack-q2-gate (pack-matrix-q2-0-emmu s.hot-gate 0 st.moed st.hdim))
                               (set! s.prepack-q2-up   (pack-matrix-q2-0-emmu s.hot-up   0 st.moed st.hdim))
                               (set! s.prepack-q2-down (pack-matrix-q2-0-emmu s.hot-down 0 st.hdim st.moed))
                               (set! s.prepack-gen s.generation)))
                           (wlp (fx+ idx eff-w))))))))
               (slp (fx+ w 1))))
           (let jlp ((w 0))
             (when (fx< w eff-w)
               (host-thread-join! (vector-ref ths w))
               (jlp (fx+ w 1))))
           (set! st.prepack-builds (fx+ st.prepack-builds nj))
           (set! st.q2-packs (fx+ st.q2-packs (fx* nj 3)))
           (elastic-slab-record-telemetry! 0 (fx* nj 3))
           nj))))))

;; ── Two-Phase Non-Blocking Demotion & Autonomous Prewave Refinement ──────────
(def (physical-elastic-moe-prewave-refinement-budget (regime : :symbol)) => :fixnum
  (cond ((eq? regime 'nominal) 2) ((eq? regime 'coexist-trim) 1) (else 0)))

(def (physical-elastic-moe-pending-refinements (store : physical-elastic-moe-store)) => :fixnum
  (length (physical-elastic-moe-store-refinement-queue store)))

(def (physical-elastic-moe-step-refinement! (store : physical-elastic-moe-store)) => :symbol
  (using (st store :- physical-elastic-moe-store)
    (if (null? st.refinement-queue) 'empty
      (let* ((job (car st.refinement-queue))
             (sl  (physical-elastic-moe-slab-ref store (elastic-refinement-job-layer job)
                                                       (elastic-refinement-job-eid job))))
        (set! st.refinement-queue (cdr st.refinement-queue))
        (if (or (not sl)
                (not (fx= (physical-expert-slab-generation sl) (elastic-refinement-job-target-gen job)))
                (not (eq? (physical-expert-slab-tier sl) 'q2-eora))
                (not (q2-eora-matrix? (physical-expert-slab-q2-gate sl)))
                (not (q2-eora-matrix? (physical-expert-slab-q2-up sl)))
                (not (q2-eora-matrix? (physical-expert-slab-q2-down sl))))
          (begin (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1)) 'stale-rejected)
          (using (s sl :- physical-expert-slab)
            (let ((ok? (physical-elastic-read-cold-into!
                         store sl st.scratch-exact-gate st.scratch-exact-up st.scratch-exact-down)))
              (if (or (not ok?)
                      (not (fx= s.generation (elastic-refinement-job-target-gen job)))
                      (not (eq? s.tier 'q2-eora)))
                (begin (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1)) 'stale-rejected)
                (let ((rk (elastic-refinement-job-req-rank job)) (its (elastic-refinement-job-iters job)))
                  (fit-eora-residual! s.q2-gate st.scratch-exact-gate 0 rk iters: its enforce-q4-bound?: #t)
                  (fit-eora-residual! s.q2-up   st.scratch-exact-up   0 rk iters: its enforce-q4-bound?: #t)
                  (fit-eora-residual! s.q2-down st.scratch-exact-down 0 rk iters: its enforce-q4-bound?: #t)
                  (set! st.eora-fits (fx+ st.eora-fits 3))
                  (elastic-slab-record-telemetry! 1 3)
                  (set! st.refinements-installed (fx+ st.refinements-installed 1))
                  'installed)))))))))

(def (physical-elastic-moe-step-prewave-refinements! (store : physical-elastic-moe-store)
                                                     (regime : :symbol)) => :fixnum
  (let ((budget (physical-elastic-moe-prewave-refinement-budget regime)))
    (let lp ((k 0) (ran 0))
      (if (fx>= k budget) ran
        (if (eq? (physical-elastic-moe-step-refinement! store) 'empty) ran
          (lp (fx+ k 1) (fx+ ran 1)))))))

(def (physical-elastic-moe-drain-refinements! (store : physical-elastic-moe-store)
                                              workers: (workers 0)) => :fixnum
  (using (st store :- physical-elastic-moe-store)
    (let* ((pend  (length st.refinement-queue))
           (eff-w (cond
                    ((or (fx<= pend 1) (hermetic-virtual-thread? (host-thread-current))) 1)
                    ((fx> workers 0) (fxmin workers pend))
                    ((and (fx>= pend 2) (fx>= (fx* st.moed st.hdim) 16384)) (fxmin 4 pend))
                    (else 1))))
      (if (fx<= eff-w 1)
        (let lp ((n 0)) (if (eq? (physical-elastic-moe-step-refinement! store) 'empty) n (lp (fx+ n 1))))
        (let* ((n1    (fxmax 1 (fx* st.moed st.hdim)))
               (n3    (fxmax 1 (fx* st.hdim st.moed)))
               (gbs   (make-vector eff-w #f)) (ubs (make-vector eff-w #f))
               (dbs   (make-vector eff-w #f)) (rbs (make-vector eff-w #f)))
          (let ilp ((k 0))
            (when (fx< k eff-w)
              (vector-set! gbs k (make-f32vector n1 0.0))
              (vector-set! ubs k (make-f32vector n1 0.0))
              (vector-set! dbs k (make-f32vector n3 0.0))
              (vector-set! rbs k (make-f32vector (fxmax n1 n3) 0.0))
              (ilp (fx+ k 1))))
          (let blp ((ran 0))
            (if (null? st.refinement-queue)
              ran
              (let-values (((batch stale-n)
                            (let glp ((acc '()) (nb 0) (sn 0))
                              (if (or (null? st.refinement-queue) (fx>= nb eff-w))
                                (values (reverse acc) sn)
                                (let* ((job (car st.refinement-queue))
                                       (sl  (physical-elastic-moe-slab-ref
                                              store (elastic-refinement-job-layer job)
                                              (elastic-refinement-job-eid job))))
                                  (set! st.refinement-queue (cdr st.refinement-queue))
                                  (if (or (not sl)
                                          (not (fx= (physical-expert-slab-generation sl) (elastic-refinement-job-target-gen job)))
                                          (not (eq? (physical-expert-slab-tier sl) 'q2-eora))
                                          (not (q2-eora-matrix? (physical-expert-slab-q2-gate sl)))
                                          (not (q2-eora-matrix? (physical-expert-slab-q2-up sl)))
                                          (not (q2-eora-matrix? (physical-expert-slab-q2-down sl))))
                                    (begin (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1))
                                           (glp acc nb (fx+ sn 1)))
                                    (let* ((gb (vector-ref gbs nb)) (ub (vector-ref ubs nb)) (db (vector-ref dbs nb))
                                           (ok? (physical-elastic-read-cold-into! store sl gb ub db)))
                                      (if (or (not ok?)
                                              (not (fx= (physical-expert-slab-generation sl) (elastic-refinement-job-target-gen job)))
                                              (not (eq? (physical-expert-slab-tier sl) 'q2-eora)))
                                        (begin (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1))
                                               (glp acc nb (fx+ sn 1)))
                                        (glp (cons (vector sl gb ub db (vector-ref rbs nb)
                                                           (elastic-refinement-job-req-rank job)
                                                           (elastic-refinement-job-iters job))
                                                   acc)
                                             (fx+ nb 1) sn)))))))))
                (let ((nb (length batch)))
                  (if (fx= nb 0)
                    (blp (fx+ ran stale-n))
                    (let ((ths (make-vector nb #f)))
                      (let slp ((bs batch) (k 0))
                        (when (pair? bs)
                          (let ((it (car bs)))
                            (vector-set! ths k
                              (host-thread-spawn/name 'edvm-eora-refine-worker
                                (lambda ()
                                  (let ((sl (vector-ref it 0)) (gb (vector-ref it 1))
                                        (ub (vector-ref it 2)) (db (vector-ref it 3))
                                        (rb (vector-ref it 4)) (rk (vector-ref it 5))
                                        (its (vector-ref it 6)))
                                    (using (s sl :- physical-expert-slab)
                                      (fit-eora-residual! s.q2-gate gb 0 rk iters: its enforce-q4-bound?: #t scratch-res: rb)
                                      (fit-eora-residual! s.q2-up   ub 0 rk iters: its enforce-q4-bound?: #t scratch-res: rb)
                                      (fit-eora-residual! s.q2-down db 0 rk iters: its enforce-q4-bound?: #t scratch-res: rb)))))))
                          (slp (cdr bs) (fx+ k 1))))
                      (let jlp ((k 0))
                        (when (fx< k nb) (host-thread-join! (vector-ref ths k)) (jlp (fx+ k 1))))
                      (set! st.eora-fits (fx+ st.eora-fits (fx* nb 3)))
                      (elastic-slab-record-telemetry! 1 (fx* nb 3))
                      (set! st.refinements-installed (fx+ st.refinements-installed nb))
                      (blp (fx+ ran (fx+ stale-n nb))))))))))))))

(def (physical-elastic-moe-transition-slot! (store : physical-elastic-moe-store)
                                            (layer : :fixnum) (eid : :fixnum)
                                            (old-tier : :symbol) (new-tier : :symbol)) => :fixnum
  (let ((sl (physical-elastic-moe-slab-ref store layer eid)))
    (if (or (not sl) (eq? old-tier new-tier)) 0
      (using (st store :- physical-elastic-moe-store)
        (using (s sl :- physical-expert-slab)
          (let ((before  (physical-elastic-moe-slab-live-bytes sl))
                (pre-gen s.generation))
            (set! s.generation (fx+ s.generation 1))
            (set! s.exact-access-count 0)
            (physical-elastic-moe-exact-window-invalidate! store layer eid)
            (cond
              ((eq? new-tier 'q2-eora)
               (when (and (f32vector? s.hot-gate) (f32vector? s.hot-up) (f32vector? s.hot-down))
                 (let-values (((qg qu qd)
                               (if (physical-elastic-slab-prepack-valid? sl pre-gen)
                                 (let ((pg s.prepack-q2-gate) (pu s.prepack-q2-up) (pd s.prepack-q2-down))
                                   (physical-elastic-clear-slab-prepack! sl)
                                   (set! st.prepack-hits (fx+ st.prepack-hits 1))
                                   (values pg pu pd))
                                 (begin
                                   (when (or (q2-eora-matrix? s.prepack-q2-gate) (fx> s.prepack-gen 0))
                                     (set! st.prepack-stale-drops (fx+ st.prepack-stale-drops 1)))
                                   (physical-elastic-clear-slab-prepack! sl)
                                   (set! st.q2-packs (fx+ st.q2-packs 3))
                                   (elastic-slab-record-telemetry! 0 3)
                                   (values (pack-matrix-q2-0-emmu s.hot-gate 0 st.moed st.hdim)
                                           (pack-matrix-q2-0-emmu s.hot-up   0 st.moed st.hdim)
                                           (pack-matrix-q2-0-emmu s.hot-down 0 st.hdim st.moed))))))
                   (if (and st.async-eora-demote? st.backing-open? (fx> st.eora-rank 0))
                     (begin
                       (set! st.refinement-queue
                             (append st.refinement-queue
                                     (list (make-elastic-refinement-job layer eid s.generation
                                                                        st.eora-rank st.power-iters))))
                       (set! st.refinements-enqueued (fx+ st.refinements-enqueued 1)))
                     (when (fx> st.eora-rank 0)
                       (fit-eora-residual! qg s.hot-gate 0 st.eora-rank iters: st.power-iters)
                       (fit-eora-residual! qu s.hot-up   0 st.eora-rank iters: st.power-iters)
                       (fit-eora-residual! qd s.hot-down 0 st.eora-rank iters: st.power-iters)
                       (set! st.eora-fits (fx+ st.eora-fits 3))
                       (elastic-slab-record-telemetry! 1 3)))
                   (set! s.q2-gate qg) (set! s.q2-up qu) (set! s.q2-down qd)
                   (set! s.hot-gate #f) (set! s.hot-up #f) (set! s.hot-down #f)
                   (set! st.hot-drops (fx+ st.hot-drops 1))))
               (set! s.tier 'q2-eora))
              ((eq? new-tier 'q2-warm)
               (physical-elastic-clear-slab-prepack! sl)
               (when (q2-eora-matrix? s.q2-gate) (drop-eora-factors! s.q2-gate))
               (when (q2-eora-matrix? s.q2-up)   (drop-eora-factors! s.q2-up))
               (when (q2-eora-matrix? s.q2-down) (drop-eora-factors! s.q2-down))
               (set! s.hot-gate #f) (set! s.hot-up #f) (set! s.hot-down #f)
               (set! st.eora-drops (fx+ st.eora-drops 1)) (set! s.tier 'q2-warm))
              ((eq? new-tier 'cold-unloaded)
               (physical-elastic-clear-slab-prepack! sl)
               (set! s.hot-gate #f) (set! s.hot-up #f) (set! s.hot-down #f)
               (set! s.q2-gate  #f) (set! s.q2-up  #f) (set! s.q2-down  #f)
               (set! st.cold-drops (fx+ st.cold-drops 1)) (set! s.tier 'cold-unloaded))
              ((or (eq? new-tier 'hot-resident) (eq? new-tier 'base-core))
               (physical-elastic-clear-slab-prepack! sl)
               (when (not (f32vector? s.hot-gate))
                 (let-values (((ok? wg wu wd) (physical-elastic-read-cold-alloc! store sl)))
                   (when ok?
                     (set! s.hot-gate wg) (set! s.hot-up wu) (set! s.hot-down wd)
                     (set! s.q2-gate #f) (set! s.q2-up #f) (set! s.q2-down #f)
                     (set! s.seal-valid? #t))))
               (set! s.tier new-tier)))
            (let* ((after (physical-elastic-moe-slab-live-bytes sl))
                   (freed (fxmax 0 (fx- before after))))
              (when (fx> freed 0)
                (set! st.physical-bytes-freed (+ st.physical-bytes-freed freed))
                (elastic-slab-record-telemetry! 7 (fxmax 1 (fxquotient freed 1024))))
              freed)))))))

;; ── Tri-Backend GPU Indirect Dispatch Planning & Host Fused Execution ────────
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
                                    (hdim : :fixnum) (moed : :fixnum) (act-fn : :procedure)) => :void
  (let jlp ((j 0))
    (when (##fx< j m)
      (let ((xb (##vector-ref xbs-vec j))
            (gb (##vector-ref gate-bs j))
            (ub (##vector-ref up-bs   j))
            (ab (##vector-ref act-bs  j))
            (ob (##vector-ref outs-vec j)))
        (matvec-offset-f32! wg 0 xb gb moed hdim)
        (matvec-offset-f32! wu 0 xb ub moed hdim)
        (act-fn gb ub ab moed)
        (matvec-offset-f32! wd 0 ab ob hdim moed))
      (jlp (##fx+ j 1))))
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
                                                     (act-fn : :procedure)) => :void
  (using (st store :- physical-elastic-moe-store)
    (%exec-exact-f32-expert-batch! wg wu wd xbs-vec gate-bs up-bs act-bs outs-vec m st.hdim st.moed act-fn))
  (void))

(def (physical-elastic-moe-exec-readonly-group! (store : physical-elastic-moe-store)
                                                (sl : physical-expert-slab) (path : :symbol)
                                                (xbs-vec : :vector) (gate-bs : :vector)
                                                (up-bs : :vector) (act-bs : :vector)
                                                (outs-vec : :vector) (m : :fixnum)
                                                (act-fn : :procedure) (scratch-vx : :f32vector)
                                                verify-seals?: (verify-seals? #f)) => :void
  (using (st store :- physical-elastic-moe-store)
    (using (s sl :- physical-expert-slab)
      (if (or (eq? path 'fused-q2-eora) (eq? path 'fused-q2-warm))
        (begin
          (when verify-seals?
            (unless (and (q2-eora-matrix? s.q2-gate) (q2-eora-matrix? s.q2-up) (q2-eora-matrix? s.q2-down)
                         (verify-q2-eora-matrix-seal? s.q2-gate)
                         (verify-q2-eora-matrix-seal? s.q2-up)
                         (verify-q2-eora-matrix-seal? s.q2-down))
              (error "physical-elastic-moe-exec-readonly-group!: fail-closed seal violation" s.layer s.eid)))
          (if (fx= m 1)
            (let ((xb (vector-ref xbs-vec 0)) (gb (vector-ref gate-bs 0))
                  (ub (vector-ref up-bs 0))   (ab (vector-ref act-bs 0))
                  (ob (vector-ref outs-vec 0)))
              (q2-eora-matvec-f32! s.q2-gate xb gb scratch-vx)
              (q2-eora-matvec-f32! s.q2-up   xb ub scratch-vx)
              (act-fn gb ub ab st.moed)
              (q2-eora-matvec-f32! s.q2-down ab ob scratch-vx))
            (begin
              (q2-eora-matvec-batch-f32! s.q2-gate xbs-vec gate-bs m scratch-vx)
              (q2-eora-matvec-batch-f32! s.q2-up   xbs-vec up-bs   m scratch-vx)
              (let jlp ((j 0))
                (when (##fx< j m)
                  (act-fn (##vector-ref gate-bs j) (##vector-ref up-bs j) (##vector-ref act-bs j) st.moed)
                  (jlp (##fx+ j 1))))
              (q2-eora-matvec-batch-f32! s.q2-down act-bs outs-vec m scratch-vx))))
        (%exec-exact-f32-expert-batch! s.hot-gate s.hot-up s.hot-down
                                       xbs-vec gate-bs up-bs act-bs outs-vec m st.hdim st.moed act-fn))))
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
               (q2-eora-matvec-f32! s.q2-gate xb gate-b st.scratch-vx)
               (q2-eora-matvec-f32! s.q2-up   xb up-b   st.scratch-vx)
               (act-fn gate-b up-b act-b st.moed)
               (q2-eora-matvec-f32! s.q2-down act-b tmp-o st.scratch-vx)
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
