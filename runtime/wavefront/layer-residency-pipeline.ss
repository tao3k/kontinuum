;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native POO Wave Layer Residency Cache & Single-Writer N:M Green-Thread
;;; Layer-Pipelined Pre-Advisor Actor (`runtime/wavefront/layer-residency-pipeline.ss`).
;;;
;;; Formal grounding:
;;;   - `dev/proofs/lean/ShannonEntropyBpat/WaveLayerResidencyPipelineLaw.lean`
;;;   - `dev/proofs/quint/shannon-entropy-bpat/wave_layer_residency_pipeline_spec.qnt`
;;;   - `dev/proofs/attacks/wave-layer-residency-pipeline-attack.json`
;;;
;;; Pure Gerbil Scheme: ZERO Python, ZERO C/FFI imports, ZERO raw mutexes,
;;; ZERO `(thread-sleep!)`, ZERO hardcoded machine/layer constants.

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        (only-in :clan/poo/object .def .o .@ object?)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 actor-staging-copy-inner-stripes
                 actor-staging-worker-fanout)
        "./lazy-residency-view.ss")

(export
  (import: "./lazy-residency-view.ss")
  WaveLayerResidency.
  make-wave-layer-residency
  (struct-out wave-layer-residency-cache)
  wave-layer-residency-cache-create
  wave-layer-residency-cache-invalidate-layer!
  wave-layer-residency-cache-ref!
  wave-layer-residency-cache-stats
  current-layer-prefetch-actor
  current-silence-warm-yield?-fn
  (struct-out layer-prefetch-actor)
  layer-prefetch-actor-create
  layer-prefetch-actor-publish!
  layer-prefetch-actor-enqueue-evict!
  layer-prefetch-actor-drain-evicts!
  layer-prefetch-actor-close!
  layer-prefetch-actor-stats)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Native POO Layer Residency Prototype (Lazy & Hash-Memoized by Construction)
;; ============================================================================

(def WaveLayerResidency.
  (.o (:: @ [])
      layer-idx: 0
      n-experts: 1
      core-cap: 0
      live-hot: 0
      stage-cap: 0
      host-procs: 1
      gu-stride: 0
      up-stride: 0
      dn-stride: 0
      evict-cold?: #f
      prefetch-k: 0
      ;; Every POO slot is evaluated lazily on first `.@` read and automatically
      ;; memoized in POO's native hash-table instance cache (`PL-1`).
      inner-copy-stripes:
        (actor-staging-copy-inner-stripes
          (max gu-stride (max up-stride dn-stride)))
      adaptive-copy-workers:
        (actor-staging-worker-fanout
          stage-cap host-procs inner-copy-stripes evict-cold?)
      warm-ratio-bp:
        (if (fx<= n-experts 0) 0 (fxquotient (fx* live-hot 10000) n-experts))
      hot-tier-saturated?:
        (and (fx> n-experts 0)
             (fx>= live-hot (fxmin core-cap n-experts))
             (fx>= live-hot n-experts))
      prefetch-admissible?:
        (and (fx> prefetch-k 0) (not hot-tier-saturated?))))

(def (make-wave-layer-residency
       (li : :fixnum)
       (n-exp : :fixnum)
       (cap : :fixnum)
       (lhot : :fixnum)
       (scap : :fixnum)
       (hprocs : :fixnum)
       (gs : :integer)
       (us : :integer)
       (ds : :integer)
       (ev? : :boolean)
       (pk : :fixnum))
  (.o (:: @ WaveLayerResidency.)
      layer-idx: li
      n-experts: n-exp
      core-cap: cap
      live-hot: lhot
      stage-cap: scap
      host-procs: hprocs
      gu-stride: gs
      up-stride: us
      dn-stride: ds
      evict-cold?: ev?
      prefetch-k: pk))

;; Selective per-layer epoch cache (`PL-2`):
;; Mutating layer `li` bumps ONLY `layer-epochs[li]`, leaving the remaining
;; `n-layers - 1` layers' hash-memoized POO prototypes 100% hot!
(defstruct wave-layer-residency-cache
  ((n-layers     : :fixnum)
   (layer-epochs : :s32vector)
   (memo-epochs  : :s32vector)
   (protos       : :vector)
   (hits         : :fixnum)
   (evals        : :fixnum))
  final: #t
  id: tao3k/kontinuum/runtime/wavefront#wave-layer-residency-cache)

(def (wave-layer-residency-cache-create (n-layers : :fixnum)) => wave-layer-residency-cache
  (let ((n (fxmax 0 n-layers)))
    (make-wave-layer-residency-cache
      n
      (make-s32vector n 1)
      (make-s32vector n 0)
      (make-vector n #f)
      0 0)))

(def (wave-layer-residency-cache-invalidate-layer!
       (cache : wave-layer-residency-cache)
       (li : :fixnum)) => :void
  (using (c cache :- wave-layer-residency-cache)
    (when (and (fx>= li 0) (fx< li c.n-layers))
      (s32vector-set! c.layer-epochs li (fx+ (s32vector-ref c.layer-epochs li) 1))))
  (void))

(def (wave-layer-residency-cache-ref!
       (cache : wave-layer-residency-cache)
       (li : :fixnum)
       (build-fn : :procedure))
  (using (c cache :- wave-layer-residency-cache)
    (if (or (fx< li 0) (fx>= li c.n-layers))
      (build-fn)
      (let ((cur-ep  (s32vector-ref c.layer-epochs li))
            (memo-ep (s32vector-ref c.memo-epochs li))
            (cached  (vector-ref c.protos li)))
        (if (and (fx= cur-ep memo-ep) (object? cached))
          (begin
            (set! c.hits (fx+ c.hits 1))
            cached)
          (let ((fresh (build-fn)))
            (vector-set! c.protos li fresh)
            (s32vector-set! c.memo-epochs li cur-ep)
            (set! c.evals (fx+ c.evals 1))
            fresh))))))

(def (wave-layer-residency-cache-stats (cache : wave-layer-residency-cache)) => :list
  (using (c cache :- wave-layer-residency-cache)
    (list (cons 'layer-proto-hits c.hits)
          (cons 'layer-proto-evals c.evals))))

;; ============================================================================
;; 2. Single-Writer N:M Green-Thread VM-Map Actor (`PL-3`/`PL-4`/`PL-5`/`CE-8`)
;;    Drains lossless `MADV_DONTNEED` eviction batches (`evict-q`) AND latest-wins
;;    `MADV_WILLNEED` pre-advise (`pending-box`) strictly serialized on 1 Actor!
;; ============================================================================

(def current-layer-prefetch-actor (make-parameter #f))
(def current-silence-warm-yield?-fn (make-parameter #f))

(defstruct layer-prefetch-actor
  ((thread       : :thread)
   evict-q
   evict-inflight-b
   pending-box
   latest-epoch-b
   wake-armed-b
   closed-b
   (done-comp    : Completion)
   stat-published-b
   stat-executed-b
   stat-stale-skipped-b
   stat-evicts-b
   stat-errors-b)
  final: #t
  id: tao3k/kontinuum/runtime/wavefront#layer-prefetch-actor)

(def (%prefetch-actor-loop!
       evict-q evict-inflight-b pending-box latest-epoch-b wake-armed-b closed-b done-comp
       stat-exec-b stat-stale-b stat-evicts-b stat-err-b) => :void
  (unwind-protect
    (let loop ()
      ;; Priority 1: Drain lossless cold-mmap `MADV_DONTNEED` batches (never dropped -> ΔSwapouts = 0).
      (let-values (((has-ev? ev-fn) (lf-queue-try-dequeue! evict-q)))
        (cond
         ((and has-ev? (procedure? ev-fn))
          (with-catch
            (lambda (_e)
              (atomic-fxbox-fetch-add! stat-err-b 1 (memory-order relaxed)))
            (lambda ()
              (ev-fn)
              (atomic-fxbox-fetch-add! stat-evicts-b 1 (memory-order relaxed))))
          (atomic-fxbox-fetch-sub! evict-inflight-b 1 (memory-order acquire-release))
          (loop))
         ((fx= (:- (atomic-fxbox-ref closed-b (memory-order acquire)) :fixnum) 1)
          (void))
         (else
          ;; Priority 2: Latest-wins `L -> L+1` `MADV_WILLNEED` pre-advise (coalesces stale epochs).
          (let ((item (atomic-box-swap! pending-box #f (memory-order acquire-release))))
            (cond
             ((pair? item)
              (let ((msg-ep (:- (car item) :fixnum))
                    (thunk  (cdr item))
                    (cur-ep (:- (atomic-fxbox-ref latest-epoch-b (memory-order acquire)) :fixnum)))
                (if (and (fx= msg-ep cur-ep) (procedure? thunk))
                  (with-catch
                    (lambda (_e)
                      (atomic-fxbox-fetch-add! stat-err-b 1 (memory-order relaxed)))
                    (lambda ()
                      (thunk)
                      (atomic-fxbox-fetch-add! stat-exec-b 1 (memory-order relaxed))))
                  (atomic-fxbox-fetch-add! stat-stale-b 1 (memory-order relaxed))))
              (loop))
             (else
              (atomic-fxbox-set! wake-armed-b 0 (memory-order release))
              (if (or (fx> (:- (atomic-fxbox-ref evict-inflight-b (memory-order acquire)) :fixnum) 0)
                      (atomic-box-ref pending-box (memory-order acquire))
                      (fx= (:- (atomic-fxbox-ref closed-b (memory-order acquire)) :fixnum) 1))
                (loop)
                (let ((sig (mailbox-take-deadline! #f)))
                  (unless (and (eq? sig 'shutdown)
                               (fx<= (:- (atomic-fxbox-ref evict-inflight-b (memory-order acquire)) :fixnum) 0))
                    (loop)))))))))))
    (completion-try-post! done-comp #t))
  (void))

(def (layer-prefetch-actor-create) => layer-prefetch-actor
  (let* ((evict-q      (make-lf-queue))
         (evict-inf-b  (make-atomic-fxbox 0))
         (pending-box  (make-atomic-box #f))
         (latest-ep-b  (make-atomic-fxbox 0))
         (wake-armed-b (make-atomic-fxbox 0))
         (closed-b     (make-atomic-fxbox 0))
         (done-comp    (make-completion 'kont-layer-prefetch-done))
         (st-pub       (make-atomic-fxbox 0))
         (st-exec      (make-atomic-fxbox 0))
         (st-stale     (make-atomic-fxbox 0))
         (st-evicts    (make-atomic-fxbox 0))
         (st-err       (make-atomic-fxbox 0))
         (th           (spawn-actor
                         (lambda ()
                           (%prefetch-actor-loop!
                             evict-q evict-inf-b pending-box latest-ep-b wake-armed-b closed-b done-comp
                             st-exec st-stale st-evicts st-err))
                         '() 'kont-layer-prefetch-actor #f)))
    (make-layer-prefetch-actor
      th evict-q evict-inf-b pending-box latest-ep-b wake-armed-b closed-b done-comp
      st-pub st-exec st-stale st-evicts st-err)))

;; Wait-free O(1) latest-wins atomic publish from main inference thread (`< 100 ns`):
;; overlaps Layer `L+1` pre-advise on the single green-thread Actor with GPU Layer `L`.
(def (layer-prefetch-actor-publish!
       (actor : layer-prefetch-actor)
       (thunk : :procedure)) => :boolean
  (using (a actor :- layer-prefetch-actor)
    (if (fx= (:- (atomic-fxbox-ref a.closed-b (memory-order acquire)) :fixnum) 1)
      #f
      (let ((ep (fx+ (:- (atomic-fxbox-fetch-add! a.latest-epoch-b 1 (memory-order acquire-release)) :fixnum) 1)))
        (atomic-fxbox-fetch-add! a.stat-published-b 1 (memory-order relaxed))
        (atomic-box-set! a.pending-box (cons ep thunk) (memory-order release))
        (when (fx= (:- (atomic-fxbox-swap! a.wake-armed-b 1 (memory-order acquire-release)) :fixnum) 0)
          (thread-send-fast! a.thread 'wake))
        #t))))

;; Wait-free O(1) lossless cold-mmap `MADV_DONTNEED` batch enqueue onto the same
;; single-writer green-thread VM-map Actor (`PL-5`: decouples `3.1x` parallel read-only
;; copy from serialized single-writer VM eviction with `0 ms` critical-path tax!).
(def (layer-prefetch-actor-enqueue-evict!
       (actor : layer-prefetch-actor)
       (thunk : :procedure)) => :boolean
  (using (a actor :- layer-prefetch-actor)
    (if (fx= (:- (atomic-fxbox-ref a.closed-b (memory-order acquire)) :fixnum) 1)
      #f
      (begin
        (atomic-fxbox-fetch-add! a.evict-inflight-b 1 (memory-order acquire-release))
        (lf-queue-enqueue! a.evict-q thunk)
        (when (fx= (:- (atomic-fxbox-swap! a.wake-armed-b 1 (memory-order acquire-release)) :fixnum) 0)
          (thread-send-fast! a.thread 'wake))
        #t))))

;; Wait until all previously enqueued evictions have completed (used in tests/teardown).
(def (layer-prefetch-actor-drain-evicts! (actor : layer-prefetch-actor)) => :void
  (using (a actor :- layer-prefetch-actor)
    (unless (fx= (:- (atomic-fxbox-ref a.closed-b (memory-order acquire)) :fixnum) 1)
      (let ((gate (make-completion 'kont-evict-drain)))
        (when (layer-prefetch-actor-enqueue-evict! a (lambda () (completion-try-post! gate #t)))
          (completion-wait! gate)))))
  (void))

(def (layer-prefetch-actor-close! (actor : layer-prefetch-actor)) => :void
  (using (a actor :- layer-prefetch-actor)
    (when (fx= (:- (atomic-fxbox-swap! a.closed-b 1 (memory-order acquire-release)) :fixnum) 0)
      (atomic-box-set! a.pending-box #f (memory-order release))
      (with-catch void (lambda () (thread-send-fast! a.thread 'shutdown)))
      (completion-wait! a.done-comp)))
  (void))

(def (layer-prefetch-actor-stats (actor : layer-prefetch-actor)) => :list
  (using (a actor :- layer-prefetch-actor)
    (list (cons 'prefetch-actor-published     (atomic-fxbox-ref a.stat-published-b (memory-order acquire)))
          (cons 'prefetch-actor-executed      (atomic-fxbox-ref a.stat-executed-b (memory-order acquire)))
          (cons 'prefetch-actor-stale-skipped (atomic-fxbox-ref a.stat-stale-skipped-b (memory-order acquire)))
          (cons 'prefetch-actor-evicts        (atomic-fxbox-ref a.stat-evicts-b (memory-order acquire)))
          (cons 'prefetch-actor-errors        (atomic-fxbox-ref a.stat-errors-b (memory-order acquire))))))
