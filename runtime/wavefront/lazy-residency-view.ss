;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Three-Pillar MoE Lazy Residency View & Delimited Cold-Expert
;;; Wave Multiplexer (`runtime/wavefront/lazy-residency-view.ss`).
;;;
;;; Composes Kontinuum's Three Native Scheme Parallel-Computing Pillars over
;;; MoE Base-Core vs. Dynamic Topic-Scoped Expert Residency (ZERO duplication
;;; of `ws-steal-pool`, `lazy-dep-graph`, or `temporal-scope-expert-scheduler`):
;;;   - Pillar 1 (`Std.Cache` `lazy-dep-graph`):
;;;       Models pinned Base-Core experts `[0 .. base-core-cap - 1]` (rootless,
;;;       `tier: 'pinned`, always `'ready` at revision 0), topic roots, and
;;;       lazy topic-scoped dynamic experts (`deps: ((topic T))`). Untouched cold
;;;       experts do 0 eval / 0 DMA; hot lookups are wait-free O(1) atomic acquire;
;;;       `moe-residency-dred-invalidate-topic!` surgically evicts ONLY defeated
;;;       topic slots while preserving Base-Core & unaffected topics bitwise
;;;       untouched (`LeanPoo` `frame` + Lean 4 Theorem 14).
;;;   - Pillar 2 (`Runtime.Concurrency` Chase-Lev `WSDeque` Actor Pool):
;;;       `moe-residency-prefetch-layer-async!` hydrates Layer `L+1` cold experts
;;;       on `default-ws-pool-submit-async!` while GPU runs Layer `L`, publishing
;;;       via revision-fenced `lazy-dep-publish-ready!` (stale prefetches from
;;;       defeated topics are automatically rejected — Lean 4 Theorem 5).
;;;   - Pillar 3 (`Std.Ops` `shift-one-shot-to-control-prompt` + `with-commit-barrier`):
;;;       `moe-residency-dispatch-wave-mux!` suspends cold-expert waves in
;;;       microseconds (0 tensor copy, 0 GPU bubble), dispatches ready hot waves
;;;       immediately, and resumes parked continuations exact-once inside
;;;       `with-commit-barrier` (zero duplicate token/receipt emission).
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO `make-mutex`, ZERO `thread-sleep!`, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .def .o .@ object? force-object)
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/ops/control-ops
        (only-in :tao3k/kontinuum/std/ops/clock now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!)
        :tao3k/kontinuum/std/lease/lineage-demand-expert-hot-reload
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law actor-staging-worker-fanout)
        :tao3k/kontinuum/runtime/concurrency/ws-steal-pool)

(export
  (struct-out moe-lazy-residency-view)
  (struct-out moe-wave-mux-receipt)
  MoeLazyResidencyView.
  moe-base-core-key
  moe-topic-root-key
  moe-dynamic-expert-key
  create-moe-lazy-residency-view
  moe-residency-register-topic!
  moe-residency-lookup-expert
  moe-residency-dred-invalidate-topic!
  moe-residency-prefetch-layer-async!
  moe-residency-dispatch-wave-mux!
  moe-residency-view-stats
  moe-residency-view-attach-scheduler!
  moe-residency-view-attach-pool-scheduler!
  moe-residency-view-for-scheduler
  moe-residency-view-sync-scope-footprint!
  moe-residency-view-dred-defeat-scope!
  moe-residency-view-mark-all-layers-dirty!
  moe-residency-view-layer-dirty?
  moe-residency-view-clear-layer-dirty!
  moe-residency-view-record-layer-skip!
  moe-residency-view-layer-clean-skip-ok?
  moe-residency-view-scheduler-stats
  moe-lazy-residency-view-sealed?)

;; -------------------------------------------------------------------------
;; 1. Canonical Keys & Data Structures
;; -------------------------------------------------------------------------

(def (moe-base-core-key (layer : :fixnum) (eid : :fixnum)) => :list
  (list 'base-core layer eid))

(def (moe-topic-root-key topic-id) => :list
  (list 'topic topic-id))

(def (moe-dynamic-expert-key (layer : :fixnum) topic-id (eid : :fixnum)) => :list
  (list 'expert layer topic-id eid))

(defstruct moe-lazy-residency-view
  ((name            : :symbol)
   (n-layers        : :fixnum)
   (base-core-cap   : :fixnum)
   (graph           : lazy-dep-graph)
   (policy          : :t)
   (hydrator-fn     : :procedure)
   (on-evict-fn     : :t)
   (hydrate-count-b : :t)
   (evict-count-b   : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#moe-lazy-residency-view)

(defstruct moe-wave-mux-receipt
  ((total-requests             : :fixnum)
   (hot-requests               : :fixnum)
   (cold-yielded-requests      : :fixnum)
   (hot-completed-before-cold? : :boolean)
   (shift-suspend-us           : :flonum)
   (hot-ttft-ms                : :flonum)
   (total-wall-ms              : :flonum)
   (one-shot-resumes           : :fixnum)
   (single-flight-hydrations   : :fixnum)
   (commit-barrier-blocked-dup? : :boolean)
   (results                    : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#moe-wave-mux-receipt)

;; -------------------------------------------------------------------------
;; 2. Pillar 1: Lazy POO MoE Residency Graph (Pinned Base-Core + Topic Slots)
;; -------------------------------------------------------------------------

;; Creates a live MoE lazy residency view with `n-layers` layers and permanently
;; pinned Base-Core experts `[0 .. base-core-cap - 1]`. Base-Core nodes have
;; ZERO topic dependencies so no `DRed` defeat or topic shift can ever evict them.
(def (create-moe-lazy-residency-view (name : :symbol)
                                     (n-layers : :fixnum)
                                     (base-core-cap : :fixnum)
                                     (hydrator-fn : :procedure)
                                     policy: (policy LineageDemandExpertHotReloadPolicy.)
                                     on-evict: (on-evict #f))
  => moe-lazy-residency-view
  (let* ((g (create-lazy-dep-graph name))
         (v (make-moe-lazy-residency-view
              name n-layers base-core-cap g policy hydrator-fn on-evict
              (make-atomic-fxbox 0)
              (make-atomic-fxbox 0))))
    (let lp-l ((l 0))
      (when (fx< l n-layers)
        (let lp-e ((e 0))
          (when (fx< e base-core-cap)
            (let ((k (moe-base-core-key l e)))
              (lazy-dep-register!
                g k '()
                (lambda (_dep-ref) (vector 'base-core l e 'resident))
                tier: 'pinned
                initial-value: (vector 'base-core l e 'resident)
                initially-ready?: #t))
            (lp-e (fx+ e 1))))
        (lp-l (fx+ l 1))))
    v))

;; Register a dynamic topic scope and its lazy dynamic expert descriptors
;; (`layer-expert-pairs` = `((layer . eid) ...)`). All registered dynamic
;; experts start `'cold` (0 compute, 0 DMA until actually touched).
(def (moe-residency-register-topic! (view : moe-lazy-residency-view)
                                    topic-id
                                    (layer-expert-pairs : :list))
  => :fixnum
  (let* ((g       (moe-lazy-residency-view-graph view))
         (bcap    (moe-lazy-residency-view-base-core-cap view))
         (hyd     (moe-lazy-residency-view-hydrator-fn view))
         (ev-cb   (moe-lazy-residency-view-on-evict-fn view))
         (hyd-b   (moe-lazy-residency-view-hydrate-count-b view))
         (ev-b    (moe-lazy-residency-view-evict-count-b view))
         (t-key   (moe-topic-root-key topic-id))
         (added   0))
    (unless (lazy-dep-has? g t-key)
      (lazy-dep-register! g t-key '() (lambda (_r) 'active)
                          tier: 'root initial-value: 'active initially-ready?: #t))
    (for-each
      (lambda (le)
        (let ((l (car le))
              (e (cdr le)))
          (when (fx>= e bcap)
            (let ((ek (moe-dynamic-expert-key l topic-id e)))
              (unless (lazy-dep-has? g ek)
                (lazy-dep-register!
                  g ek (list t-key)
                  (lambda (_dep-ref)
                    (atomic-fxbox-fetch-add! hyd-b 1 (memory-order relaxed))
                    (hyd l topic-id e))
                  tier: 'derived
                  on-evict: (lambda (old-val)
                              (atomic-fxbox-fetch-add! ev-b 1 (memory-order relaxed))
                              (when (procedure? ev-cb)
                                (ev-cb l topic-id e old-val))))
                (set! added (fx+ added 1)))))))
      layer-expert-pairs)
    added))

;; Wait-free O(1) lookup: Base-Core `[0 .. base-core-cap - 1]` always hits in O(1);
;; dynamic experts check atomic `'ready` state without blocking or forcing.
(def (moe-residency-lookup-expert (view : moe-lazy-residency-view)
                                  (layer : :fixnum)
                                  topic-id
                                  (eid : :fixnum))
  (let ((g    (moe-lazy-residency-view-graph view))
        (bcap (moe-lazy-residency-view-base-core-cap view)))
    (if (fx< eid bcap)
      (lazy-dep-try-ref g (moe-base-core-key layer eid))
      (let ((ek (moe-dynamic-expert-key layer topic-id eid)))
        (if (lazy-dep-has? g ek)
          (lazy-dep-try-ref g ek)
          (values #f 'unregistered))))))

;; Surgical `DRed` causal defeat or topic shift: clears ONLY dynamic expert
;; slots belonging to `topic-id`, preserving 100% of Base-Core slots and 100%
;; of unaffected topics bitwise untouched (`LeanPoo` `frame` + Theorem 14).
(def (moe-residency-dred-invalidate-topic! (view : moe-lazy-residency-view)
                                           topic-id
                                           reason: (reason : :symbol := 'dred-topic-defeat))
  => lazy-patch-receipt
  (let ((t-key (moe-topic-root-key topic-id)))
    (lazy-dep-apply-patch!
      (moe-lazy-residency-view-graph view)
      (list t-key)
      reason: reason
      overrides: (list (cons t-key 'active)))))

;; -------------------------------------------------------------------------
;; 3. Pillar 2: Async Layer `L+1` Hydration on Chase-Lev `WSDeque` Actor Pool
;; -------------------------------------------------------------------------

;; Non-blocking asynchronous prefetch of cold dynamic experts for `(layer, topic-id)`
;; on the persistent Chase-Lev `WSDeque` Actor Pool (`ws-steal-pool.ss`).
;; Uses single-flight CAS (`lazy-dep-claim-hydrating!`) + revision-fenced
;; `lazy-dep-publish-ready!` (automatically rejects stale hydrations if a
;; concurrent `DRed` defeat invalidates the topic mid-flight).
(def (moe-residency-prefetch-layer-async! (view : moe-lazy-residency-view)
                                          (layer : :fixnum)
                                          topic-id
                                          (expert-ids : :list)
                                          max-workers: (max-workers : :fixnum := 0))
  => ws-async-handle
  (let* ((g     (moe-lazy-residency-view-graph view))
         (bcap  (moe-lazy-residency-view-base-core-cap view))
         (hyd   (moe-lazy-residency-view-hydrator-fn view))
         (hyd-b (moe-lazy-residency-view-hydrate-count-b view))
         (dyn   (filter (lambda (e)
                          (and (fx>= e bcap)
                               (lazy-dep-has? g (moe-dynamic-expert-key layer topic-id e))))
                        expert-ids))
         (evec  (list->vector dyn))
         (n     (vector-length evec))
         (hprocs (fxmax 1 (##current-vm-processor-count)))
         (w     (if (fx<= max-workers 0)
                  (fxmax 1 (actor-staging-worker-fanout (fxmax 1 n) hprocs 1 #f))
                  (fxmax 1 (fxmin (fxmax 1 n) max-workers)))))
    (default-ws-pool-submit-async!
      w n
      (lambda (_tid _scratch lo hi)
        (let lp ((i lo))
          (when (fx< i hi)
            (let* ((eid (vector-ref evec i))
                   (ek  (moe-dynamic-expert-key layer topic-id eid)))
              (let-values (((won? rev) (lazy-dep-claim-hydrating! g ek)))
                (when won?
                  (with-catch
                    (lambda (ex)
                      (lazy-dep-abort-hydrating! g ek rev)
                      (raise ex))
                    (lambda ()
                      (atomic-fxbox-fetch-add! hyd-b 1 (memory-order relaxed))
                      (let ((val (hyd layer topic-id eid)))
                        (lazy-dep-publish-ready! g ek rev val)))))))
            (lp (fx+ i 1)))))
      1)))

;; -------------------------------------------------------------------------
;; 4. Pillar 3: Delimited-Continuation Cold-Expert Yield Wave Multiplexer
;; -------------------------------------------------------------------------

(def (%resolve-all-hot view layer topic-id expert-ids)
  (let lp ((es expert-ids) (acc '()) (missing '()))
    (if (null? es)
      (values (reverse acc) (reverse missing))
      (let ((e (car es)))
        (let-values (((hit? val) (moe-residency-lookup-expert view layer topic-id e)))
          (if hit?
            (lp (cdr es) (cons (cons e val) acc) missing)
            (lp (cdr es) acc (cons e missing))))))))

;; Multiplexes a mixed batch of MoE wave requests `((req-id layer topic-id expert-ids) ...)`:
;;   - Cold-expert requests claim single-flight hydration onto the Chase-Lev `WSDeque`
;;     Actor Pool and IMMEDIATELY suspend via `shift-one-shot-to-control-prompt`
;;     (zero tensor copy, zero head-of-line GPU bubble).
;;   - Hot-expert requests execute immediately via `(exec-wave-fn req-id layer topic-id expert-alist)`
;;     inside `with-commit-barrier`.
;;   - Once background hydration publishes `'ready`, parked one-shot continuations
;;     resume exact-once inside `with-commit-barrier` (verified non-duplication).
(def (moe-residency-dispatch-wave-mux! (view : moe-lazy-residency-view)
                                       (requests : :list)
                                       (exec-wave-fn : :procedure)
                                       max-workers: (max-workers : :fixnum := 0))
  => moe-wave-mux-receipt
  (let* ((t0           (now-s))
         (g            (moe-lazy-residency-view-graph view))
         (prompt-tok   (make-prompt-token 'moe-cold-expert-mux))
         (parked       '())   ;; list of (vector req-id layer topic-id missing-eids resume-k)
         (ws-handles   '())
         (hot-results  '())
         (cold-results '())
         (hot-n        0)
         (cold-n       0)
         (resumes-n    0)
         (shift-us-sum 0.0)
         (hot-ttft-ms  0.0)
         (hot-before?  #f)
         (hyd-before   (:- (atomic-fxbox-ref (moe-lazy-residency-view-hydrate-count-b view) (memory-order acquire)) :fixnum))
         (barrier-ok?  #f))
    ;; Verify `with-commit-barrier` structurally forbids any shift inside commit phase
    (with-catch
      (lambda (e) (when (commit-barrier-error? e) (set! barrier-ok? #t)))
      (lambda ()
        (call-with-control-prompt
          prompt-tok
          (lambda ()
            (with-commit-barrier 'moe-wave-commit
              (lambda () (shift-one-shot-to-control-prompt prompt-tok (lambda (_k _promote) 'illegal)))))
          (lambda (_v) 'never))))
    ;; Phase 1: Walk every request. Cold-expert requests suspend immediately via
    ;; `shift-one-shot-to-control-prompt`; hot requests execute immediately!
    (for-each
      (lambda (req)
        (let ((req-id (list-ref req 0))
              (layer  (list-ref req 1))
              (topic  (list-ref req 2))
              (eids   (list-ref req 3)))
          (call-with-control-prompt
            prompt-tok
            (lambda ()
              (let-values (((hot-alist missing) (%resolve-all-hot view layer topic eids)))
                (if (null? missing)
                  (let ((out (with-commit-barrier 'moe-hot-wave
                               (lambda () (exec-wave-fn req-id layer topic hot-alist)))))
                    (set! hot-n (fx+ hot-n 1))
                    (when (fx= hot-n 1)
                      (set! hot-ttft-ms (fl* (fl- (now-s) t0) 1000.0)))
                    (set! hot-results (cons (cons req-id out) hot-results)))
                  (begin
                    ;; Launch non-blocking Chase-Lev WSDeque hydration before suspending
                    (set! ws-handles
                      (cons (moe-residency-prefetch-layer-async!
                              view layer topic missing max-workers: max-workers)
                            ws-handles))
                    (let* ((st0 (now-s))
                           (resumed-alist
                            (shift-one-shot-to-control-prompt
                              prompt-tok
                              (lambda (k _promote)
                                (set! shift-us-sum (fl+ shift-us-sum (fl* (fl- (now-s) st0) 1.0e6)))
                                (set! cold-n (fx+ cold-n 1))
                                (set! parked (cons (vector req-id layer topic eids missing k) parked))
                                'suspended))))
                      (let ((out (with-commit-barrier 'moe-resumed-cold-wave
                                   (lambda () (exec-wave-fn req-id layer topic resumed-alist)))))
                        (set! resumes-n (fx+ resumes-n 1))
                        (set! cold-results (cons (cons req-id out) cold-results))))))))
            (lambda (_suspended) (void)))))
      requests)
    ;; Check whether hot waves completed BEFORE cold experts finished hydrating
    (when (and (fx> hot-n 0) (pair? parked))
      (let* ((p0   (car parked))
             (l0   (vector-ref p0 1))
             (t0id (vector-ref p0 2))
             (m0   (car (vector-ref p0 4))))
        (let-values (((hit? _v) (moe-residency-lookup-expert view l0 t0id m0)))
          (set! hot-before? (not hit?)))))
    ;; Phase 2: Await async Chase-Lev WSDeque hydration and resume each parked
    ;; one-shot continuation exact-once.
    (for-each ws-pool-await-async! ws-handles)
    (for-each
      (lambda (pk)
        (let* ((l    (vector-ref pk 1))
               (tid  (vector-ref pk 2))
               (eids (vector-ref pk 3))
               (k    (vector-ref pk 5)))
          (let wait-ready ()
            (let-values (((alist missing) (%resolve-all-hot view l tid eids)))
              (if (null? missing)
                (k alist)
                (begin
                  ;; Fallback sync force if an unregistered/re-patched key remained
                  (for-each (lambda (m)
                              (let ((ek (moe-dynamic-expert-key l tid m)))
                                (when (lazy-dep-has? g ek)
                                  (lazy-dep-ref g ek))))
                            missing)
                  (host-thread-yield!)
                  (wait-ready)))))))
      (reverse parked))
    (let* ((wall-ms   (flmax 0.001 (fl* (fl- (now-s) t0) 1000.0)))
           (hyd-after (:- (atomic-fxbox-ref (moe-lazy-residency-view-hydrate-count-b view) (memory-order acquire)) :fixnum))
           (avg-sh    (if (fx> cold-n 0) (fl/ shift-us-sum (exact->inexact cold-n)) 0.0)))
      (make-moe-wave-mux-receipt
        (length requests) hot-n cold-n hot-before?
        avg-sh hot-ttft-ms wall-ms resumes-n
        (fxmax 0 (fx- hyd-after hyd-before))
        barrier-ok?
        (append (reverse hot-results) (reverse cold-results))))))

(def (moe-residency-view-stats (view : moe-lazy-residency-view)) => :list
  (append
    (list (cons 'name (moe-lazy-residency-view-name view))
          (cons 'n-layers (moe-lazy-residency-view-n-layers view))
          (cons 'base-core-cap (moe-lazy-residency-view-base-core-cap view))
          (cons 'hydrations (atomic-fxbox-ref (moe-lazy-residency-view-hydrate-count-b view) (memory-order acquire)))
          (cons 'evictions (atomic-fxbox-ref (moe-lazy-residency-view-evict-count-b view) (memory-order acquire))))
    (lazy-dep-graph-stats (moe-lazy-residency-view-graph view))))

;; -------------------------------------------------------------------------
;; 6. Live Production Scheduler Bridge (`temporal-scope-expert-scheduler`)
;;    Attaches a persistent `MoeLazyResidencyView.` (`Std.Cache` `lazy-dep-graph`)
;;    to every `temporal-scope-scheduler` so `DRed` defeat/close/remove performs
;;    surgical single-topic invalidation while preserving Base-Core & sibling
;;    topics 100% cache-hot (`O(1)` wait-free atomic hits).
;; -------------------------------------------------------------------------

(def +scheduler-lazy-residency-views+ (make-concurrent-table 16 eq? eq?-hash))

;; Per-scheduler incremental layer-dirty tracker paired with `moe-lazy-residency-view`:
;; records which exact layers were touched by `seed-footprint!` or `DRed` `lazy-patch-receipt`
;; so `temporal-scope-reconcile!` can short-circuit untouched clean layers in `O(1)`!
(defstruct %sched-lazy-binding
  ((view        : moe-lazy-residency-view)
   (dirty-vec   : :s32vector)
   (skip-cnt-b  : :t))
  final: #t)

(def (moe-residency-view-attach-scheduler! sch
                                           (n-layers : :fixnum)
                                           (base-core-cap : :fixnum)
                                           (hydrator-fn : :procedure))
  => moe-lazy-residency-view
  (let ((existing (concurrent-table-ref +scheduler-lazy-residency-views+ sch #f)))
    (if (%sched-lazy-binding? existing)
      (%sched-lazy-binding-view (:- existing %sched-lazy-binding))
      (let* ((nl   (fxmax 1 n-layers))
             (view (create-moe-lazy-residency-view
                     'temporal-scope-live-residency
                     nl base-core-cap hydrator-fn))
             (bind (make-%sched-lazy-binding
                     view
                     (make-s32vector nl 1)
                     (make-atomic-fxbox 0))))
        (concurrent-table-set! +scheduler-lazy-residency-views+ sch bind)
        view))))

(def (moe-residency-view-attach-pool-scheduler! sch
                                                (n-layers : :fixnum)
                                                (base-core-cap : :fixnum)
                                                (e2s-vec : :vector)
                                                (n-experts : :fixnum))
  => moe-lazy-residency-view
  (moe-residency-view-attach-scheduler!
    sch n-layers base-core-cap
    (lambda (l _tid eid)
      (let ((sl (if (and (fx>= l 0) (fx< l (vector-length e2s-vec)) (fx>= eid 0) (fx< eid n-experts))
                  (s32vector-ref (:- (vector-ref e2s-vec l) :s32vector) eid)
                  -1)))
        (cons l (cons eid sl))))))

(def (moe-residency-view-for-scheduler sch)
  (let ((b (concurrent-table-ref +scheduler-lazy-residency-views+ sch #f)))
    (and (%sched-lazy-binding? b)
         (%sched-lazy-binding-view (:- b %sched-lazy-binding)))))

(def (moe-residency-view-mark-all-layers-dirty! sch) => :void
  (let ((b-opt (concurrent-table-ref +scheduler-lazy-residency-views+ sch #f)))
    (when (%sched-lazy-binding? b-opt)
      (let* ((dv (%sched-lazy-binding-dirty-vec (:- b-opt %sched-lazy-binding)))
             (nl (s32vector-length dv)))
        (let lp ((l 0))
          (when (fx< l nl)
            (s32vector-set! dv l 1)
            (lp (fx+ l 1)))))))
  (void))

(def (moe-residency-view-layer-dirty? sch (layer : :fixnum)) => :boolean
  (let ((b-opt (concurrent-table-ref +scheduler-lazy-residency-views+ sch #f)))
    (if (not (%sched-lazy-binding? b-opt))
      #t
      (let ((dv (%sched-lazy-binding-dirty-vec (:- b-opt %sched-lazy-binding))))
        (if (and (fx>= layer 0) (fx< layer (s32vector-length dv)))
          (not (fx= (s32vector-ref dv layer) 0))
          #t)))))

(def (moe-residency-view-clear-layer-dirty! sch (layer : :fixnum)) => :void
  (let ((b-opt (concurrent-table-ref +scheduler-lazy-residency-views+ sch #f)))
    (when (%sched-lazy-binding? b-opt)
      (let ((dv (%sched-lazy-binding-dirty-vec (:- b-opt %sched-lazy-binding))))
        (when (and (fx>= layer 0) (fx< layer (s32vector-length dv)))
          (s32vector-set! dv layer 0)))))
  (void))

(def (moe-residency-view-record-layer-skip! sch) => :void
  (let ((b-opt (concurrent-table-ref +scheduler-lazy-residency-views+ sch #f)))
    (when (%sched-lazy-binding? b-opt)
      (atomic-fxbox-fetch-add!
        (%sched-lazy-binding-skip-cnt-b (:- b-opt %sched-lazy-binding))
        1 (memory-order relaxed))))
  (void))

;; Returns `#t` iff layer `l` is clean in the scheduler's `lazy-dep-graph` dirty vector
;; AND has zero retracted unbinds, zero missing desired experts, zero scheduled prewarms,
;; and zero per-scope quota excess (`owned[sid] <= quota[sid]` for all `sid`).
(def (moe-residency-view-layer-clean-skip-ok? sch (layer : :fixnum)
                                              oc-ht ql-ht
                                              (unbind-sl : :list)
                                              (miss-need : :fixnum)
                                              (sched-vecs : :list))
  => :boolean
  (and (not (moe-residency-view-layer-dirty? sch layer))
       (null? unbind-sl)
       (fx= miss-need 0)
       (null? sched-vecs)
       (let ((excess? #f))
         (hash-for-each
           (lambda (sid cnt)
             (when (and (fixnum? cnt) (fx> (:- cnt :fixnum) (hash-ref ql-ht sid 0)))
               (set! excess? #t)))
           oc-ht)
         (not excess?))))

(def (moe-residency-view-sync-scope-footprint! sch
                                               (scope-id : :string)
                                               (layer-scores-vec : :vector)
                                               (n-layers : :fixnum)
                                               (n-experts : :fixnum)
                                               (max-per-layer : :fixnum := 8))
  => :fixnum
  (let ((b-opt (concurrent-table-ref +scheduler-lazy-residency-views+ sch #f)))
    (if (not (%sched-lazy-binding? b-opt))
      0
      (let* ((bind  (:- b-opt %sched-lazy-binding))
             (view  (%sched-lazy-binding-view bind))
             (dv    (%sched-lazy-binding-dirty-vec bind))
             (dv-n  (s32vector-length dv))
             (cap-b (moe-lazy-residency-view-base-core-cap view))
             (pairs '()))
        (let llp ((l 0))
          (when (fx< l n-layers)
            (let ((scv (vector-ref layer-scores-vec l)))
              (when (s32vector? scv)
                (let ((sv (:- scv :s32vector))
                      (taken 0))
                  (let elp ((e cap-b))
                    (when (and (fx< e n-experts) (fx< taken max-per-layer))
                      (when (fx> (s32vector-ref sv e) 0)
                        (set! pairs (cons (cons l e) pairs))
                        (set! taken (fx+ taken 1)))
                      (elp (fx+ e 1))))
                  (when (and (fx> taken 0) (fx< l dv-n))
                    (s32vector-set! dv l 1)))))
            (llp (fx+ l 1))))
        (moe-residency-register-topic! view scope-id (reverse pairs))))))

(def (moe-residency-view-dred-defeat-scope! sch (scope-id : :string)) => :fixnum
  (let ((b-opt (concurrent-table-ref +scheduler-lazy-residency-views+ sch #f)))
    (if (not (%sched-lazy-binding? b-opt))
      0
      (let* ((bind (:- b-opt %sched-lazy-binding))
             (view (%sched-lazy-binding-view bind))
             (dv   (%sched-lazy-binding-dirty-vec bind))
             (dv-n (s32vector-length dv))
             (rec  (moe-residency-dred-invalidate-topic! view scope-id)))
        (if (lazy-patch-receipt? rec)
          (let ((inv-keys (lazy-patch-receipt-invalidated-keys (:- rec lazy-patch-receipt))))
            ;; Mark ONLY the exact layers touched by this surgical DRed patch dirty!
            (for-each
              (lambda (k)
                (when (and (pair? k) (eq? (car k) 'expert) (pair? (cdr k)) (fixnum? (cadr k)))
                  (let ((l (:- (cadr k) :fixnum)))
                    (when (and (fx>= l 0) (fx< l dv-n))
                      (s32vector-set! dv l 1)))))
              inv-keys)
            (length inv-keys))
          0)))))

(def (moe-residency-view-scheduler-stats sch) => :list
  (let ((b-opt (concurrent-table-ref +scheduler-lazy-residency-views+ sch #f)))
    (if (%sched-lazy-binding? b-opt)
      (let ((bind (:- b-opt %sched-lazy-binding)))
        (cons (cons 'incremental-layer-skips
                    (atomic-fxbox-ref (%sched-lazy-binding-skip-cnt-b bind) (memory-order acquire)))
              (moe-residency-view-stats (%sched-lazy-binding-view bind))))
      '())))

(.def (MoeLazyResidencyView. self [])
  create:            create-moe-lazy-residency-view
  register-topic!:   moe-residency-register-topic!
  lookup-expert:     moe-residency-lookup-expert
  dred-invalidate!:  moe-residency-dred-invalidate-topic!
  prefetch-async!:   moe-residency-prefetch-layer-async!
  dispatch-wave-mux!: moe-residency-dispatch-wave-mux!
  attach-scheduler!: moe-residency-view-attach-scheduler!
  for-scheduler:     moe-residency-view-for-scheduler
  stats:             moe-residency-view-stats)

(force-object MoeLazyResidencyView.)

(def (moe-lazy-residency-view-sealed?) => :boolean
  (if (object? MoeLazyResidencyView.) #t #f))
