;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; LeanPoo-Isomorphic Lazy POO Dependency Graph & Surgical Patch Invalidation
;;; (`std/cache/lazy-dep-graph.ss`).
;;;
;;; Native Scheme Pillar 1:
;;;   - Lazy POO prototype cells: untouched cold experts, pruned branches, and
;;;     unvisited S-Tile-Lang operator variants incur ZERO compute and ZERO DMA.
;;;   - Wait-free O(1) atomic acquire hot hits via `:std/sync/atomic`.
;;;   - Single-flight CAS hydration (`cold -> hydrating -> ready`) with revision
;;;     fencing so concurrent green threads never double-compile and stale
;;;     computations never overwrite a newer Patch revision.
;;;   - Cooperative miss hook (`on-miss`) enabling sub-microsecond one-shot
;;;     delimited-continuation suspension (`shift-one-shot-to-control-prompt`)
;;;     without blocking the caller or GPU pipeline.
;;;   - Surgical `Patch` invalidation isomorphic to `LeanPoo.Object.invalidateCaches`
;;;     & `LeanPoo.Proof.Patch`:
;;;       1. `descendant`: every finite reverse-dependency descendant is cleared.
;;;       2. `once`: diamond joins advance revision strictly once per patch.
;;;       3. `frame`: untouched nodes outside the reverse closure keep identical
;;;          revisions and cached values (zero whole-table flush).
;;;
;;; Strictly Tier-1 `Std.Cache`: ZERO upward imports, ZERO C/FFI, ZERO raw
;;; mutexes, ZERO `Any`, ZERO ASCII digits in exported symbols.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call object? force-object)
        (only-in :tao3k/kontinuum/std/ops/clock now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-yield!))

(export
  ;; Core immutable snapshots & receipts
  (struct-out lazy-cell-snap)
  (struct-out lazy-dep-node)
  (struct-out lazy-dep-graph)
  (struct-out lazy-patch-receipt)
  ;; POO prototype base & constructors
  LazyDepNodeBase.
  LazyDepGraphBase.
  create-lazy-dep-graph
  lazy-dep-register!
  lazy-dep-register-node!
  lazy-dep-node-of
  lazy-dep-keys
  lazy-dep-has?
  ;; Wait-free O(1) observation & single-flight lazy evaluation
  lazy-dep-snapshot
  lazy-dep-state
  lazy-dep-revision
  lazy-dep-try-ref
  lazy-dep-claim-hydrating!
  lazy-dep-publish-ready!
  lazy-dep-abort-hydrating!
  lazy-dep-ref
  ;; Surgical LeanPoo-isomorphic Patch invalidation
  lazy-dep-descendants
  lazy-dep-apply-patch!
  ;; Telemetry & seal
  lazy-dep-node-metrics
  lazy-dep-graph-stats
  lazy-dep-graph-sealed?)

;; -------------------------------------------------------------------------
;; 1. Immutable Atomic Cell Snapshots & Graph Records
;; -------------------------------------------------------------------------

;; Published atomically inside each node's `cell-box`.
;; `state` is strictly one of: `'cold`, `'hydrating`, `'ready`.
(defstruct lazy-cell-snap
  ((state    : :symbol)
   (revision : :fixnum)
   value)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#lazy-cell-snap)

(defstruct lazy-dep-node
  (key
   (deps      : :list)
   (tier      : :symbol)
   (compute   : :procedure)
   on-evict
   cell-box
   eval-count-b
   hit-count-b
   miss-count-b
   evict-count-b)
  final: #t
  id: tao3k/kontinuum#lazy-dep-node)

;; Immutable graph topology snapshot published via `topology-box` so concurrent
;; N:M green-thread readers never observe torn hash tables during registration.
(defstruct %lazy-topo-snap
  ((nodes-ht    :~ hash-table?)
   (rev-deps-ht :~ hash-table?))
  final: #t)

(defstruct lazy-dep-graph
  ((name          : :symbol)
   topology-box
   patch-count-b
   total-inval-b)
  final: #t
  id: tao3k/kontinuum#lazy-dep-graph)

(defstruct lazy-patch-receipt
  ((reason           : :symbol)
   (touched-keys     : :list)
   (invalidated-keys : :list)
   (preserved-count  : :fixnum)
   (evicted-count    : :fixnum)
   (patch-us         : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#lazy-patch-receipt)

;; -------------------------------------------------------------------------
;; 2. POO Prototype Facades
;; -------------------------------------------------------------------------

(.def (LazyDepNodeBase. self)
  key:      'unnamed-lazy-node
  deps:     '()
  tier:     'derived
  compute:  (lambda (_resolve) #f)
  on-evict: #f)

(.def (LazyDepGraphBase. self)
  identity: 'std-cache-lazy-dep-graph
  .make:        (lambda (name) (create-lazy-dep-graph name))
  .register!:   (lambda (g key deps compute (tier 'derived) (on-evict #f))
                  (lazy-dep-register! g key deps compute tier: tier on-evict: on-evict))
  .ref:         (lambda (g key (on-miss #f))
                  (lazy-dep-ref g key on-miss: on-miss))
  .try-ref:     (lambda (g key) (lazy-dep-try-ref g key))
  .apply-patch!:(lambda (g touched (reason 'patch) (overrides '()))
                  (lazy-dep-apply-patch! g touched reason: reason overrides: overrides))
  .stats:       (lambda (g) (lazy-dep-graph-stats g)))

;; -------------------------------------------------------------------------
;; 3. Graph Construction & Copy-on-Write Atomic Topology Registration
;; -------------------------------------------------------------------------

(def (create-lazy-dep-graph (name : :symbol := 'lazy-dep-graph))
  => lazy-dep-graph
  (let ((init-topo (make-%lazy-topo-snap (make-hash-table) (make-hash-table))))
    (lazy-dep-graph
      name
      (make-atomic-box init-topo)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (%graph-topo (g : lazy-dep-graph)) => %lazy-topo-snap
  (:- (atomic-box-ref (lazy-dep-graph-topology-box g) (memory-order acquire))
      %lazy-topo-snap))

(def (%clone-ht (ht :~ hash-table?))
  (let ((out (make-hash-table)))
    (hash-for-each (lambda (k v) (hash-put! out k v)) ht)
    out))

(def (%list-contains-equal? (xs : :list) x) => :boolean
  (let lp ((cur xs))
    (cond
      ((null? cur) #f)
      ((equal? (car cur) x) #t)
      (else (lp (cdr cur))))))

(def (lazy-dep-register! (g : lazy-dep-graph)
                         key
                         (deps : :list)
                         (compute : :procedure)
                         tier: (tier : :symbol := 'derived)
                         on-evict: (on-evict #f)
                         initial-value: (init-val #f)
                         initially-ready?: (init-ready? : :boolean := #f))
  => lazy-dep-node
  (let* ((snap (make-lazy-cell-snap (if init-ready? 'ready 'cold) 0 (if init-ready? init-val #f)))
         (node (make-lazy-dep-node
                 key deps tier compute on-evict
                 (make-atomic-box snap)
                 (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0))))
    (let cas ()
      (let* ((prev   (%graph-topo g))
             (nodes2 (%clone-ht (%lazy-topo-snap-nodes-ht prev)))
             (revs2  (%clone-ht (%lazy-topo-snap-rev-deps-ht prev))))
        (hash-put! nodes2 key node)
        (for-each
          (lambda (dep-k)
            (let ((cur (or (hash-get revs2 dep-k) '())))
              (unless (%list-contains-equal? cur key)
                (hash-put! revs2 dep-k (cons key cur)))))
          deps)
        (let ((next (make-%lazy-topo-snap nodes2 revs2)))
          (if (eq? (atomic-box-compare-and-swap!
                     (lazy-dep-graph-topology-box g)
                     prev next (memory-order acquire-release))
                   prev)
            node
            (cas)))))))

(def (lazy-dep-register-node! (g : lazy-dep-graph) node-proto)
  => lazy-dep-node
  (unless (object? node-proto)
    (error "lazy-dep-register-node!: expected POO prototype" node-proto))
  (lazy-dep-register!
    g
    (.@ node-proto key)
    (.@ node-proto deps)
    (.@ node-proto compute)
    tier: (.@ node-proto tier)
    on-evict: (.@ node-proto on-evict)))

(def (lazy-dep-node-of (g : lazy-dep-graph) key)
  (hash-get (%lazy-topo-snap-nodes-ht (%graph-topo g)) key))

(def (lazy-dep-has? (g : lazy-dep-graph) key) => :boolean
  (if (lazy-dep-node-of g key) #t #f))

(def (lazy-dep-keys (g : lazy-dep-graph)) => :list
  (hash-keys (%lazy-topo-snap-nodes-ht (%graph-topo g))))

;; -------------------------------------------------------------------------
;; 4. Wait-Free O(1) Reads & Single-Flight CAS Hydration Protocol
;; -------------------------------------------------------------------------

(def (lazy-dep-snapshot (g : lazy-dep-graph) key)
  (let ((n (lazy-dep-node-of g key)))
    (unless n (error "lazy-dep-snapshot: unknown key" key))
    (:- (atomic-box-ref (lazy-dep-node-cell-box n) (memory-order acquire))
        lazy-cell-snap)))

(def (lazy-dep-state (g : lazy-dep-graph) key) => :symbol
  (lazy-cell-snap-state (lazy-dep-snapshot g key)))

(def (lazy-dep-revision (g : lazy-dep-graph) key) => :fixnum
  (lazy-cell-snap-revision (lazy-dep-snapshot g key)))

;; Wait-free O(1) try-read: returns `(values #t val)` on hot hit, `(values #f state)` on cold/hydrating.
(def (lazy-dep-try-ref (g : lazy-dep-graph) key)
  (let ((n (lazy-dep-node-of g key)))
    (unless n (error "lazy-dep-try-ref: unknown key" key))
    (let ((s (:- (atomic-box-ref (lazy-dep-node-cell-box n) (memory-order acquire))
                 lazy-cell-snap)))
      (if (eq? (lazy-cell-snap-state s) 'ready)
        (begin
          (atomic-fxbox-fetch-add! (lazy-dep-node-hit-count-b n) 1 (memory-order relaxed))
          (values #t (lazy-cell-snap-value s)))
        (values #f (lazy-cell-snap-state s))))))

;; Single-flight CAS claim: atomically transitions `('cold, rev) -> ('hydrating, rev)`.
;; Returns `(values #t rev)` strictly to the single winner; returns `(values #f current-snap)`
;; to any concurrent runner (eliminating thundering-herd duplicate compilation/DMA).
(def (lazy-dep-claim-hydrating! (g : lazy-dep-graph) key)
  (let ((n (lazy-dep-node-of g key)))
    (unless n (error "lazy-dep-claim-hydrating!: unknown key" key))
    (let* ((box  (lazy-dep-node-cell-box n))
           (prev (:- (atomic-box-ref box (memory-order acquire)) lazy-cell-snap)))
      (if (not (eq? (lazy-cell-snap-state prev) 'cold))
        (values #f prev)
        (let* ((rev  (lazy-cell-snap-revision prev))
               (next (make-lazy-cell-snap 'hydrating rev #f)))
          (if (eq? (atomic-box-compare-and-swap! box prev next (memory-order acquire-release))
                   prev)
            (begin
              (atomic-fxbox-fetch-add! (lazy-dep-node-miss-count-b n) 1 (memory-order relaxed))
              (values #t rev))
            (values #f (:- (atomic-box-ref box (memory-order acquire)) lazy-cell-snap))))))))

;; Revision-fenced release publication: transitions `('hydrating, expected-rev) -> ('ready, expected-rev, val)`.
;; Returns `#t` if published, `#f` if a concurrent Patch advanced the revision mid-flight
;; (in which case stale `val` is rejected and never poisons the newer revision!).
(def (lazy-dep-publish-ready! (g : lazy-dep-graph) key (expected-rev : :fixnum) val)
  => :boolean
  (let ((n (lazy-dep-node-of g key)))
    (unless n (error "lazy-dep-publish-ready!: unknown key" key))
    (let* ((box  (lazy-dep-node-cell-box n))
           (prev (:- (atomic-box-ref box (memory-order acquire)) lazy-cell-snap)))
      (if (and (eq? (lazy-cell-snap-state prev) 'hydrating)
               (fx= (lazy-cell-snap-revision prev) expected-rev))
        (let ((next (make-lazy-cell-snap 'ready expected-rev val)))
          (if (eq? (atomic-box-compare-and-swap! box prev next (memory-order acquire-release))
                   prev)
            (begin
              (atomic-fxbox-fetch-add! (lazy-dep-node-eval-count-b n) 1 (memory-order relaxed))
              #t)
            #f))
        #f))))

;; Reverts `('hydrating, expected-rev) -> ('cold, expected-rev)` on unwind/error.
(def (lazy-dep-abort-hydrating! (g : lazy-dep-graph) key (expected-rev : :fixnum))
  => :void
  (let ((n (lazy-dep-node-of g key)))
    (when n
      (let* ((box  (lazy-dep-node-cell-box n))
             (prev (:- (atomic-box-ref box (memory-order acquire)) lazy-cell-snap)))
        (when (and (eq? (lazy-cell-snap-state prev) 'hydrating)
                   (fx= (lazy-cell-snap-revision prev) expected-rev))
          (atomic-box-compare-and-swap!
            box prev (make-lazy-cell-snap 'cold expected-rev #f)
            (memory-order acquire-release))))))
  (void))

;; Primary lazy POO slot resolution:
;;   - O(1) wait-free acquire hit when `'ready`
;;   - Optional `on-miss` hook `(lambda (graph node snap) ...)` for Pillar 3
;;     one-shot delimited-continuation suspension on `'cold` / `'hydrating`
;;   - Single-flight CAS hydration with revision fencing otherwise.
(def (lazy-dep-ref (g : lazy-dep-graph) key on-miss: (on-miss #f))
  (let ((n (lazy-dep-node-of g key)))
    (unless n (error "lazy-dep-ref: unknown key" key))
    (let lp ()
      (let* ((box  (lazy-dep-node-cell-box n))
             (snap (:- (atomic-box-ref box (memory-order acquire)) lazy-cell-snap))
             (st   (lazy-cell-snap-state snap)))
        (cond
          ((eq? st 'ready)
           (atomic-fxbox-fetch-add! (lazy-dep-node-hit-count-b n) 1 (memory-order relaxed))
           (lazy-cell-snap-value snap))
          (on-miss
           ;; Delegate to cooperative suspension / async hydration handler;
           ;; handler may shift-one-shot and resume once published, then return val.
           (on-miss g n snap))
          ((eq? st 'cold)
           (let-values (((won? rev) (lazy-dep-claim-hydrating! g key)))
             (if won?
               (let ((val (with-catch
                            (lambda (e)
                              (lazy-dep-abort-hydrating! g key rev)
                              (raise e))
                            (lambda ()
                              ((lazy-dep-node-compute n)
                               (lambda (dep-k) (lazy-dep-ref g dep-k)))))))
                 (if (lazy-dep-publish-ready! g key rev val)
                   val
                   ;; Concurrent Patch bumped revision mid-flight: recompute cleanly
                   (lp)))
               (begin
                 (host-thread-yield!)
                 (lp)))))
          (else
           ;; Another green thread won single-flight hydration: yield cooperatively
           (host-thread-yield!)
           (lp)))))))

;; -------------------------------------------------------------------------
;; 5. Surgical LeanPoo-Isomorphic Patch Invalidation
;; -------------------------------------------------------------------------

;; Finite reverse-dependency BFS closure `R(touched-keys)`:
;; guarantees every descendant (including multi-path diamond joins) appears
;; strictly ONCE in the returned list (`invalidateCaches_once`).
(def (lazy-dep-descendants (g : lazy-dep-graph) (touched-keys : :list))
  => :list
  (let* ((topo    (%graph-topo g))
         (nodes   (%lazy-topo-snap-nodes-ht topo))
         (rev-ht  (%lazy-topo-snap-rev-deps-ht topo))
         (visited (make-hash-table)))
    (let bfs ((queue (let lp ((xs touched-keys) (acc '()))
                       (cond
                         ((null? xs) (reverse acc))
                         ((and (hash-key? nodes (car xs))
                               (not (hash-key? visited (car xs))))
                          (hash-put! visited (car xs) #t)
                          (lp (cdr xs) (cons (car xs) acc)))
                         (else (lp (cdr xs) acc)))))
              (order '()))
      (if (null? queue)
        (reverse order)
        (let* ((cur  (car queue))
               (kids (or (hash-get rev-ht cur) '()))
               (add  (let lk ((ks kids) (a '()))
                       (cond
                         ((null? ks) (reverse a))
                         ((and (hash-key? nodes (car ks))
                               (not (hash-key? visited (car ks))))
                          (hash-put! visited (car ks) #t)
                          (lk (cdr ks) (cons (car ks) a)))
                         (else (lk (cdr ks) a))))))
          (bfs (append (cdr queue) add) (cons cur order)))))))

;; Apply a surgical `Patch` (`LeanPoo.Proof.Patch` + `LeanPoo.Object.invalidateCaches`):
;;   - Clears ONLY `affected = lazy-dep-descendants(g, touched-keys)`
;;   - Advances each affected node's `revision` strictly by `+1`
;;   - Preserves every node outside `affected` bitwise untouched (`frame`)
;;   - Optional `overrides` alist `((key . new-val) ...)` immediately publishes
;;     ready root values at `revision + 1` while clearing their derived descendants.
(def (lazy-dep-apply-patch! (g : lazy-dep-graph)
                            (touched-keys : :list)
                            reason: (reason : :symbol := 'patch)
                            overrides: (overrides : :list := '()))
  => lazy-patch-receipt
  (let* ((t0       (now-s))
         (topo     (%graph-topo g))
         (nodes-ht (%lazy-topo-snap-nodes-ht topo))
         (total-n  (hash-length nodes-ht))
         (affected (lazy-dep-descendants g touched-keys))
         (evicted  0))
    (for-each
      (lambda (k)
        (let ((n (hash-get nodes-ht k)))
          (when n
            (let ((ov-pair (assoc k overrides)))
              (let cas ()
                (let* ((box  (lazy-dep-node-cell-box n))
                       (prev (:- (atomic-box-ref box (memory-order acquire)) lazy-cell-snap))
                       (nrev (fx+ (lazy-cell-snap-revision prev) 1))
                       (next (if ov-pair
                               (make-lazy-cell-snap 'ready nrev (cdr ov-pair))
                               (make-lazy-cell-snap 'cold nrev #f))))
                  (if (eq? (atomic-box-compare-and-swap!
                             box prev next (memory-order acquire-release))
                           prev)
                    (when (eq? (lazy-cell-snap-state prev) 'ready)
                      (set! evicted (fx+ evicted 1))
                      (atomic-fxbox-fetch-add! (lazy-dep-node-evict-count-b n) 1 (memory-order relaxed))
                      (let ((ev-fn (lazy-dep-node-on-evict n)))
                        (when (procedure? ev-fn)
                          (ev-fn (lazy-cell-snap-value prev)))))
                    (cas))))))))
      affected)
    (atomic-fxbox-fetch-add! (lazy-dep-graph-patch-count-b g) 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! (lazy-dep-graph-total-inval-b g) (length affected) (memory-order relaxed))
    (let* ((patch-us (fl* (fl- (now-s) t0) 1.0e6))
           (pres-n   (fxmax 0 (fx- total-n (length affected)))))
      (make-lazy-patch-receipt
        reason touched-keys affected pres-n evicted patch-us))))

;; -------------------------------------------------------------------------
;; 6. Telemetry & Seal
;; -------------------------------------------------------------------------

(def (lazy-dep-node-metrics (g : lazy-dep-graph) key) => :list
  (let ((n (lazy-dep-node-of g key)))
    (unless n (error "lazy-dep-node-metrics: unknown key" key))
    (let ((s (:- (atomic-box-ref (lazy-dep-node-cell-box n) (memory-order acquire))
                 lazy-cell-snap)))
      `((key         . ,key)
        (tier        . ,(lazy-dep-node-tier n))
        (state       . ,(lazy-cell-snap-state s))
        (revision    . ,(lazy-cell-snap-revision s))
        (eval-count  . ,(atomic-fxbox-ref (lazy-dep-node-eval-count-b n) (memory-order acquire)))
        (hit-count   . ,(atomic-fxbox-ref (lazy-dep-node-hit-count-b n) (memory-order acquire)))
        (miss-count  . ,(atomic-fxbox-ref (lazy-dep-node-miss-count-b n) (memory-order acquire)))
        (evict-count . ,(atomic-fxbox-ref (lazy-dep-node-evict-count-b n) (memory-order acquire)))))))

(def (lazy-dep-graph-stats (g : lazy-dep-graph)) => :list
  (let* ((topo   (%graph-topo g))
         (nodes  (%lazy-topo-snap-nodes-ht topo))
         (total  0)
         (ready  0)
         (cold   0)
         (evals  0)
         (hits   0)
         (misses 0))
    (hash-for-each
      (lambda (_k n)
        (set! total (fx+ total 1))
        (let ((st (lazy-cell-snap-state
                    (:- (atomic-box-ref (lazy-dep-node-cell-box n) (memory-order acquire))
                        lazy-cell-snap))))
          (cond
            ((eq? st 'ready) (set! ready (fx+ ready 1)))
            ((eq? st 'cold)  (set! cold  (fx+ cold 1)))))
        (set! evals  (fx+ evals  (atomic-fxbox-ref (lazy-dep-node-eval-count-b n) (memory-order acquire))))
        (set! hits   (fx+ hits   (atomic-fxbox-ref (lazy-dep-node-hit-count-b n) (memory-order acquire))))
        (set! misses (fx+ misses (atomic-fxbox-ref (lazy-dep-node-miss-count-b n) (memory-order acquire)))))
      nodes)
    `((name            . ,(lazy-dep-graph-name g))
      (total-nodes     . ,total)
      (ready-nodes     . ,ready)
      (cold-nodes      . ,cold)
      (total-evals     . ,evals)
      (total-hits      . ,hits)
      (total-misses    . ,misses)
      (patch-count     . ,(atomic-fxbox-ref (lazy-dep-graph-patch-count-b g) (memory-order acquire)))
      (total-inval     . ,(atomic-fxbox-ref (lazy-dep-graph-total-inval-b g) (memory-order acquire))))))

(def (lazy-dep-graph-sealed?) => :boolean
  (if (and (object? LazyDepNodeBase.)
           (object? LazyDepGraphBase.)
           (eq? (.@ LazyDepGraphBase. identity) 'std-cache-lazy-dep-graph))
    #t
    #f))
