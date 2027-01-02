;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-prepack-refine
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Physical Elastic MoE Weight Binding, Incremental Sealed Sidecar Pre-Packing
;;; (O(1) Foreground Yield), Autonomous Prewave EoRA Refinement, and Two-Phase
;;; Slot Tier Transitions (< 400 LOC, zero C/FFI, zero raw mutexes).

(import (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name host-thread-join! host-thread-current
                 hermetic-virtual-thread?)
        "./intent-moe-residency.ss"
        "./elastic-slab-kernels.ss"
        "./physical-elastic-moe-exact-window.ss")

(export
  physical-elastic-moe-bind-model-weights!
  physical-elastic-moe-set-rank-schedule!
  physical-elastic-moe-slot-eora-rank
  physical-elastic-moe-prewave-prepack-budget
  physical-elastic-moe-prepack-slot!
  physical-elastic-moe-step-prewave-prepacks!
  physical-elastic-moe-prepack-all-hot!
  physical-elastic-moe-prewave-refinement-budget
  physical-elastic-moe-pending-refinements
  physical-elastic-moe-step-refinement!
  physical-elastic-moe-step-prewave-refinements!
  physical-elastic-moe-drain-refinements!
  physical-elastic-moe-transition-slot!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%copy-f32-slice (src : :f32vector) (off : :fixnum) (len : :fixnum)) => :f32vector
  (let ((dst (make-f32vector len 0.0))) (subf32vector-move! src off (fx+ off len) dst 0) dst))

;; Optional per-store heterogeneous EoRA rank schedule (zero struct ABI churn).
;; Accepts `#f` to clear, a vector of per-layer `s32vector`/`vector`, or a flat `s32vector`.
(def %physical-elastic-rank-schedules (make-hash-table-eq))

(def (physical-elastic-moe-set-rank-schedule! (store : physical-elastic-moe-store) rank-sched) => :void
  (if rank-sched
    (hash-put! %physical-elastic-rank-schedules store rank-sched)
    (hash-remove! %physical-elastic-rank-schedules store))
  (void))

(def (physical-elastic-moe-slot-eora-rank (store : physical-elastic-moe-store)
                                          (layer : :fixnum) (eid : :fixnum)) => :fixnum
  (using (st store :- physical-elastic-moe-store)
    (let ((sched (hash-ref %physical-elastic-rank-schedules store #f)))
      (cond
        ((not sched) st.eora-rank)
        ((and (vector? sched) (fx>= layer 0) (fx< layer (vector-length sched)))
         (let ((lv (vector-ref sched layer)))
           (cond
             ((and (s32vector? lv) (fx>= eid 0) (fx< eid (s32vector-length lv)))
              (fxmin 16 (fxmax 0 (s32vector-ref lv eid))))
             ((and (vector? lv) (fx>= eid 0) (fx< eid (vector-length lv)) (fixnum? (vector-ref lv eid)))
              (fxmin 16 (fxmax 0 (vector-ref lv eid))))
             (else st.eora-rank))))
        ((s32vector? sched)
         (let ((idx (fx+ (fx* layer st.n-experts) eid)))
           (if (and (fx>= idx 0) (fx< idx (s32vector-length sched)))
             (fxmin 16 (fxmax 0 (s32vector-ref sched idx)))
             st.eora-rank)))
        (else st.eora-rank)))))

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
                 (not (f32vector? s.hot-gate)) (not (f32vector? s.hot-up)) (not (f32vector? s.hot-down)))
             'skipped)
            ((physical-elastic-slab-prepack-valid? sl s.generation) 'already-fresh)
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
                      (if (and sl (eq? (physical-expert-slab-tier sl) 'hot-resident)
                               (f32vector? (physical-expert-slab-hot-gate sl))
                               (f32vector? (physical-expert-slab-hot-up sl))
                               (f32vector? (physical-expert-slab-hot-down sl))
                               (not (physical-elastic-slab-prepack-valid? sl (physical-expert-slab-generation sl))))
                        (elp (fx+ e 1) (cons sl a)) (elp (fx+ e 1) a))))))))
           (nj    (vector-length eligible))
           (eff-w (cond ((or (fx<= nj 1) (hermetic-virtual-thread? (host-thread-current))) 1)
                        ((fx> workers 0) (fxmin workers nj))
                        ((and (fx>= nj 4) (fx>= (fx* st.moed st.hdim) 16384)) (fxmin 4 nj))
                        (else 1))))
      (cond
        ((fx= nj 0) 0)
        ((fx<= eff-w 1)
         (let lp ((i 0))
           (when (fx< i nj)
             (using (s (vector-ref eligible i) :- physical-expert-slab)
               (set! s.prepack-q2-gate (pack-matrix-q2-0-emmu s.hot-gate 0 st.moed st.hdim))
               (set! s.prepack-q2-up   (pack-matrix-q2-0-emmu s.hot-up   0 st.moed st.hdim))
               (set! s.prepack-q2-down (pack-matrix-q2-0-emmu s.hot-down 0 st.hdim st.moed))
               (set! s.prepack-gen s.generation))
             (lp (fx+ i 1))))
         (set! st.prepack-builds (fx+ st.prepack-builds nj))
         (set! st.q2-packs (fx+ st.q2-packs (fx* nj 3)))
         (elastic-slab-record-telemetry! 0 (fx* nj 3)) nj)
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
                           (using (s (vector-ref eligible idx) :- physical-expert-slab)
                             (set! s.prepack-q2-gate (pack-matrix-q2-0-emmu s.hot-gate 0 st.moed st.hdim))
                             (set! s.prepack-q2-up   (pack-matrix-q2-0-emmu s.hot-up   0 st.moed st.hdim))
                             (set! s.prepack-q2-down (pack-matrix-q2-0-emmu s.hot-down 0 st.hdim st.moed))
                             (set! s.prepack-gen s.generation))
                           (wlp (fx+ idx eff-w))))))))
               (slp (fx+ w 1))))
           (let jlp ((w 0)) (when (fx< w eff-w) (host-thread-join! (vector-ref ths w)) (jlp (fx+ w 1))))
           (set! st.prepack-builds (fx+ st.prepack-builds nj))
           (set! st.q2-packs (fx+ st.q2-packs (fx* nj 3)))
           (elastic-slab-record-telemetry! 0 (fx* nj 3)) nj))))))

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
           (eff-w (cond ((or (fx<= pend 1) (hermetic-virtual-thread? (host-thread-current))) 1)
                        ((fx> workers 0) (fxmin workers pend))
                        ((and (fx>= pend 2) (fx>= (fx* st.moed st.hdim) 16384)) (fxmin 4 pend))
                        (else 1))))
      (if (fx<= eff-w 1)
        (let lp ((n 0)) (if (eq? (physical-elastic-moe-step-refinement! store) 'empty) n (lp (fx+ n 1))))
        (let* ((n1 (fxmax 1 (fx* st.moed st.hdim))) (n3 (fxmax 1 (fx* st.hdim st.moed)))
               (gbs (make-vector eff-w #f)) (ubs (make-vector eff-w #f))
               (dbs (make-vector eff-w #f)) (rbs (make-vector eff-w #f)))
          (let ilp ((k 0))
            (when (fx< k eff-w)
              (vector-set! gbs k (make-f32vector n1 0.0)) (vector-set! ubs k (make-f32vector n1 0.0))
              (vector-set! dbs k (make-f32vector n3 0.0)) (vector-set! rbs k (make-f32vector (fxmax n1 n3) 0.0))
              (ilp (fx+ k 1))))
          (let blp ((ran 0))
            (if (null? st.refinement-queue) ran
              (let-values (((batch stale-n)
                            (let glp ((acc '()) (nb 0) (sn 0))
                              (if (or (null? st.refinement-queue) (fx>= nb eff-w))
                                (values (reverse acc) sn)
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
                                                           (elastic-refinement-job-iters job)) acc)
                                             (fx+ nb 1) sn)))))))))
                (let ((nb (length batch)))
                  (if (fx= nb 0) (blp (fx+ ran stale-n))
                    (let ((ths (make-vector nb #f)))
                      (let slp ((bs batch) (k 0))
                        (when (pair? bs)
                          (let ((it (car bs)))
                            (vector-set! ths k
                              (host-thread-spawn/name 'edvm-eora-refine-worker
                                (lambda ()
                                  (using (s (vector-ref it 0) :- physical-expert-slab)
                                    (fit-eora-residual! s.q2-gate (vector-ref it 1) 0 (vector-ref it 5) iters: (vector-ref it 6) enforce-q4-bound?: #t scratch-res: (vector-ref it 4))
                                    (fit-eora-residual! s.q2-up   (vector-ref it 2) 0 (vector-ref it 5) iters: (vector-ref it 6) enforce-q4-bound?: #t scratch-res: (vector-ref it 4))
                                    (fit-eora-residual! s.q2-down (vector-ref it 3) 0 (vector-ref it 5) iters: (vector-ref it 6) enforce-q4-bound?: #t scratch-res: (vector-ref it 4)))))))
                          (slp (cdr bs) (fx+ k 1))))
                      (let jlp ((k 0)) (when (fx< k nb) (host-thread-join! (vector-ref ths k)) (jlp (fx+ k 1))))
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
                   (let ((slot-rk (physical-elastic-moe-slot-eora-rank store layer eid)))
                     (if (and st.async-eora-demote? st.backing-open? (fx> slot-rk 0))
                       (begin
                         (set! st.refinement-queue
                               (append st.refinement-queue
                                       (list (make-elastic-refinement-job layer eid s.generation
                                                                          slot-rk st.power-iters))))
                         (set! st.refinements-enqueued (fx+ st.refinements-enqueued 1)))
                       (when (fx> slot-rk 0)
                         (fit-eora-residual! qg s.hot-gate 0 slot-rk iters: st.power-iters)
                         (fit-eora-residual! qu s.hot-up   0 slot-rk iters: st.power-iters)
                         (fit-eora-residual! qd s.hot-down 0 slot-rk iters: st.power-iters)
                         (set! st.eora-fits (fx+ st.eora-fits 3))
                         (elastic-slab-record-telemetry! 1 3))))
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
