;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/collapse-frontier-cache
;;; Feature:   POO Lazy Hash-Memoized Collapse Frontier Cache, GPU-Overlapped
;;;            Chase-Lev `WSDeque` Frontier Pre-Hydration, & Multi-Drafter
;;;            Disjoint Branch Grafting (`EpistemicCollapseParallelFrontierAndLazyMemoLaw`).
;;;
;;; Wires Kontinuum's Three Native Scheme Parallel-Computing Pillars directly into
;;; `Runtime.EpistemicCollapse` decode (ZERO C/FFI, ZERO Python, ZERO `server/`,
;;; ZERO `make-mutex`, ZERO `Any`, ZERO hardcoded machine constants):
;;;   - Pillar 1 (`Std.Cache` `lazy-dep-graph`):
;;;       Separates `'regime-root -> 'governance-snap` from `'corpus-root -> (frontier anchor ctx)`
;;;       so token commits surgically invalidate ONLY frontier cells while framing
;;;       governance snapshots untouched (`CP-3`), with wait-free O(1) atomic-acquire
;;;       hot lookups (`CP-1`) and single-flight revision-fenced publishes (`CP-2`).
;;;   - Pillar 2 (`Runtime.Concurrency` `ws-steal-pool`):
;;;       `collapse-frontier-prefetch-async!` runs read-only isolated multi-drafter
;;;       frontier probes concurrently on `N` Chase-Lev `WSDeque` Actors while the
;;;       exclusive Metal GPU verify ticket executes (`max_concurrent_device == 1`).
;;;   - Pillar 3 (`Std.Ops` `control-ops`):
;;;       `collapse-frontier-overlap-mode` fails closed to `'commit-safe-sync`
;;;       whenever `(current-commit-barrier-depth) > 0` (`CP-5`).
;;;   - Multi-Drafter Disjoint Grafting (`CP-4`):
;;;       `collapse-frontier-graft-multi-aux!` fuses independent immutable branches
;;;       (`TraceJIT`, `EpistemicContext`, `Suffix`, `MbPool`) into spare verification
;;;       slots `< df-cap` without shared-buffer clobbering (`0-ULP` GPU verified).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ object? force-object)
        :tao3k/kontinuum/std/cache/objects
        (only-in :tao3k/kontinuum/std/ops/control-ops current-commit-barrier-depth)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law actor-staging-worker-fanout)
        :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
        "../../speculative-roi-gate.ss"
        "../../dflash-tree-builder.ss")

(export
  (struct-out collapse-governance-snap)
  (struct-out collapse-aux-branch)
  (struct-out collapse-frontier-entry)
  (struct-out collapse-frontier-cache)
  CollapseFrontierCache.
  collapse-frontier-ctx-hash
  collapse-frontier-overlap-mode
  collapse-corpus-seed-overlap-mode
  collapse-corpus-seed-signature
  create-collapse-frontier-cache
  collapse-frontier-cache-governance-snap
  collapse-frontier-cache-decoding-cfg
  collapse-frontier-cache-patch-regime!
  collapse-frontier-cache-patch-corpus!
  collapse-frontier-try-ref
  collapse-frontier-publish-sync!
  collapse-frontier-prefetch-async!
  collapse-frontier-await-prefetch!
  collapse-frontier-seed-corpus-async!
  collapse-frontier-await-corpus-seed!
  collapse-frontier-corpus-seed-sig-matches?
  collapse-frontier-clear-corpus-seed-sig!
  collapse-frontier-graft-multi-aux!
  collapse-extend-linear-spine-from-aux!
  collapse-frontier-cache-stats
  collapse-frontier-cache-sealed?)

;; ---------------------------------------------------------------------------
;; 1. Immutable POO Snapshots & Multi-Drafter Auxiliary Branch Records
;; ---------------------------------------------------------------------------

(defstruct collapse-governance-snap
  ((df-smin  : :fixnum)
   (df-vcap  : :fixnum)
   (df-br?   : :boolean)
   (df-hw    : :fixnum)
   (has-rec? : :boolean)
   (has-moe? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#collapse-governance-snap)

;; Isolated immutable auxiliary draft branch (ZERO shared `v-toks-buf` aliasing!).
(defstruct collapse-aux-branch
  ((src       : :symbol)
   (toks      : :s32vector)
   (pars      : :s32vector)
   (len       : :fixnum)
   (branches  : :fixnum)
   (match-len : :fixnum)
   (tj-hit?   : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#collapse-aux-branch)

;; Immutable fused frontier entry cached under `(list 'frontier anchor-tok ctx-hash)`.
(defstruct collapse-frontier-entry
  ((anchor-tok   : :fixnum)
   (ctx-hash     : :fixnum)
   (primary-opt  : :t)      ;; `#f` or `collapse-aux-branch`
   (extra-list   : :list))  ;; list of additional disjoint `collapse-aux-branch`es
  transparent: #t
  final: #t
  id: tao3k/kontinuum#collapse-frontier-entry)

(defstruct collapse-frontier-cache
  ((name              : :symbol)
   (graph             : lazy-dep-graph)
   (max-cells         : :fixnum)
   (active-cells-b    : :t)
   (pending-ws-b      : :t)   ;; atomic-box holding `#f` or `ws-async-handle`
   (seed-ws-b         : :t)   ;; atomic-box holding `#f` or `ws-async-handle` (`PO-1`)
   (seed-sig-b        : :t)   ;; atomic-box holding `#f` or `(vector n t0 tmid tlast)` (`PO-1`)
   (gov-hits-b        : :t)
   (frontier-hits-b   : :t)
   (frontier-misses-b : :t)
   (prefetch-waves-b  : :t)
   (prefetch-cells-b  : :t)
   (corpus-seeds-async-b : :t)
   (multi-grafts-b    : :t)
   (corpus-patches-b  : :t)
   (regime-patches-b  : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#collapse-frontier-cache)

;; ---------------------------------------------------------------------------
;; 2. Pure Lean-Bound Hash, Dispatch Mode, & Multi-Drafter Graft Predicates
;; ---------------------------------------------------------------------------

;; Fast 54-bit deterministic fixnum context hash (`(p2, p1, cur-tok, epoch)`).
(def (collapse-frontier-ctx-hash (p2 : :fixnum)
                                 (p1 : :fixnum)
                                 (cur-tok : :fixnum)
                                 (epoch : :fixnum := 0)) => :fixnum
  (let* ((a  (fxand (fx+ p2 1) #x3FFFF))
         (b  (fxand (fx+ p1 1) #x3FFFF))
         (c  (fxand (fx+ cur-tok 1) #x3FFFF))
         (e  (fxand epoch #xFFF))
         (h1 (fxand (fxxor (fx* a 1000003) (fx* b 9176)) #x3FFFFFFF))
         (h2 (fxand (fxxor (fx* h1 1000033) c) #x3FFFFFFF)))
    (fxand (fxxor (fx* h2 65599) e) #x3FFFFFFF)))

;; Exact Lean `selectCollapseOverlapMode` (`CP-5`):
;; admits Chase-Lev `WSDeque` overlapped frontier pre-hydration strictly when
;; `has-actors? ∧ frontier-count > 1 ∧ eff-workers > 1 ∧ commit-barrier-depth == 0`,
;; failing closed to `'commit-safe-sync` inside any commit barrier!
(def (collapse-frontier-overlap-mode (has-actors? : :boolean)
                                     (frontier-count : :fixnum)
                                     (eff-workers : :fixnum)
                                     (commit-barrier-depth : :fixnum)) => :symbol
  (if (and has-actors?
           (fx> frontier-count 1)
           (fx> eff-workers 1)
           (fx= commit-barrier-depth 0))
    'actor-async-overlap
    'commit-safe-sync))

;; Exact Lean `selectCorpusSeedMode` (`PO-1`):
;; admits Chase-Lev `WSDeque` GPU-prefill-overlapped disjoint corpus seeding
;; strictly when `n-toks > 0 ∧ eff-workers > 1 ∧ commit-barrier-depth == 0`.
(def (collapse-corpus-seed-overlap-mode (n-toks : :fixnum)
                                        (eff-workers : :fixnum)
                                        (commit-barrier-depth : :fixnum)) => :symbol
  (if (and (fx> n-toks 0)
           (fx> eff-workers 1)
           (fx= commit-barrier-depth 0))
    'actor-async-seed
    'commit-safe-sync))

;; O(1) deterministic corpus token signature `(vector n t0 tmid tlast)` for
;; deduplicating early GPU-prefill-overlapped pre-seeding against turn entry.
(def (collapse-corpus-seed-signature (vec : :s32vector)) => :vector
  (let ((n (s32vector-length vec)))
    (if (fx<= n 0)
      (vector 0 -1 -1 -1)
      (vector n
              (s32vector-ref vec 0)
              (s32vector-ref vec (fxarithmetic-shift-right n 1))
              (s32vector-ref vec (fx- n 1))))))

;; ---------------------------------------------------------------------------
;; 3. Pillar 1: Lazy POO Collapse Cache (`'regime-root` ⊥ `'corpus-root`)
;; ---------------------------------------------------------------------------

(def (%frontier-key (anchor-tok : :fixnum) (ctx-hash : :fixnum)) => :list
  (list 'frontier anchor-tok ctx-hash))

(def (create-collapse-frontier-cache (name : :symbol := 'collapse-frontier-cache)
                                     max-cells: (max-cells : :fixnum := 128))
  => collapse-frontier-cache
  (let ((g (create-lazy-dep-graph name)))
    (lazy-dep-register! g 'regime-root '() (lambda (_r) 'active)
                        tier: 'root initial-value: 'active initially-ready?: #t)
    (lazy-dep-register! g 'corpus-root '() (lambda (_r) 'active)
                        tier: 'root initial-value: 'active initially-ready?: #t)
    (make-collapse-frontier-cache
      name g (fxmax 16 max-cells)
      (make-atomic-fxbox 0)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-atomic-box #f)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

;; Wait-free O(1) POO governance snapshot lookup (`CP-3`):
;; hydrates `'governance-snap` lazily ONCE per `'regime-root` revision and serves
;; all subsequent decode waves via wait-free `atomic-box-ref` (~1 us).
(def (collapse-frontier-cache-governance-snap (cache : collapse-frontier-cache)
                                              (compute-snap-fn : :procedure))
  => collapse-governance-snap
  (using (c cache :- collapse-frontier-cache)
    (let ((g c.graph))
      (unless (lazy-dep-has? g 'governance-snap)
        (lazy-dep-register! g 'governance-snap '(regime-root)
                            (lambda (_r) (compute-snap-fn))
                            tier: 'derived))
      (let-values (((hit? val) (lazy-dep-try-ref g 'governance-snap)))
        (if (and hit? (collapse-governance-snap? val))
          (begin
            (atomic-fxbox-fetch-add! c.gov-hits-b 1 (memory-order relaxed))
            (:- val collapse-governance-snap))
          (:- (lazy-dep-ref g 'governance-snap) collapse-governance-snap))))))

;; Wait-free O(1) projected `Std.Decoding` dynamic-config lookup under `'regime-root`:
;; hydrates ONCE per regime revision directly from the active POO config spec (ZERO bridge!).
;; Returns `#f` when no `Std.Decoding` tunable slot is overridden (`DirectFastEvaluator.` direct path)
;; or a fail-closed `[lo, hi]` clamped alist (`DualLayerContractEvaluator.` path).
(def (collapse-frontier-cache-decoding-cfg (cache : collapse-frontier-cache)
                                           (compute-cfg-fn : :procedure))
  (using (c cache :- collapse-frontier-cache)
    (let ((g c.graph))
      (unless (lazy-dep-has? g 'decoding-cfg)
        (lazy-dep-register! g 'decoding-cfg '(regime-root)
                            (lambda (_r) (compute-cfg-fn))
                            tier: 'derived))
      (let-values (((hit? val) (lazy-dep-try-ref g 'decoding-cfg)))
        (if hit? val (lazy-dep-ref g 'decoding-cfg))))))

;; Surgical `'regime-root` Patch: invalidates ONLY `'governance-snap` (`CP-3`).
(def (collapse-frontier-cache-patch-regime! (cache : collapse-frontier-cache)
                                            reason: (reason : :symbol := 'regime-change))
  => lazy-patch-receipt
  (using (c cache :- collapse-frontier-cache)
    (atomic-fxbox-fetch-add! c.regime-patches-b 1 (memory-order relaxed))
    (lazy-dep-apply-patch! c.graph '(regime-root)
                           reason: reason
                           overrides: '((regime-root . active)))))

;; Await any in-flight GPU-overlapped frontier pre-hydration cleanly BEFORE
;; mutating shared drafter corpus state (`CP-2` zero-race barrier).
(def (collapse-frontier-await-prefetch! (cache : collapse-frontier-cache)) => :void
  (using (c cache :- collapse-frontier-cache)
    (let ((h (atomic-box-swap! c.pending-ws-b #f (memory-order acquire-release))))
      (when (ws-async-handle? h)
        (ws-pool-await-async! (:- h ws-async-handle)))))
  (void))

;; Surgical `'corpus-root` Patch: clears dependent frontier cells while framing
;; `'governance-snap` bitwise untouched (`CP-3`, `LeanPoo` `frame`)!
(def (collapse-frontier-cache-patch-corpus! (cache : collapse-frontier-cache)
                                            reason: (reason : :symbol := 'corpus-commit))
  => lazy-patch-receipt
  (using (c cache :- collapse-frontier-cache)
    (collapse-frontier-await-prefetch! c)
    (atomic-fxbox-fetch-add! c.corpus-patches-b 1 (memory-order relaxed))
    (lazy-dep-apply-patch! c.graph '(corpus-root)
                           reason: reason
                           overrides: '((corpus-root . active)))))

;; Wait-free O(1) atomic-acquire frontier lookup (`CP-1`).
;; Returns `(values hit? entry-or-#f)`.
(def (collapse-frontier-try-ref (cache : collapse-frontier-cache)
                                (anchor-tok : :fixnum)
                                (ctx-hash : :fixnum))
  (using (c cache :- collapse-frontier-cache)
    (let ((k (%frontier-key anchor-tok ctx-hash)))
      (if (not (lazy-dep-has? c.graph k))
        (begin
          (atomic-fxbox-fetch-add! c.frontier-misses-b 1 (memory-order relaxed))
          (values #f #f))
        (let-values (((hit? val) (lazy-dep-try-ref c.graph k)))
          (if (and hit? (collapse-frontier-entry? val))
            (begin
              (atomic-fxbox-fetch-add! c.frontier-hits-b 1 (memory-order relaxed))
              (values #t (:- val collapse-frontier-entry)))
            (begin
              (atomic-fxbox-fetch-add! c.frontier-misses-b 1 (memory-order relaxed))
              (values #f #f))))))))

(def (%ensure-frontier-cell! (c : collapse-frontier-cache)
                             (anchor-tok : :fixnum)
                             (ctx-hash : :fixnum)) => :boolean
  (let ((k (%frontier-key anchor-tok ctx-hash)))
    (cond
      ((lazy-dep-has? c.graph k) #t)
      ((fx>= (:- (atomic-fxbox-ref c.active-cells-b (memory-order acquire)) :fixnum) c.max-cells)
       #f)
      (else
       (lazy-dep-register! c.graph k '(corpus-root)
                           (lambda (_r) (make-collapse-frontier-entry anchor-tok ctx-hash #f '()))
                           tier: 'derived)
       (atomic-fxbox-fetch-add! c.active-cells-b 1 (memory-order relaxed))
       #t))))

;; Publish a synchronously computed frontier entry into the POO lazy cache
;; using single-flight CAS + revision fencing (`CP-2`).
(def (collapse-frontier-publish-sync! (cache : collapse-frontier-cache)
                                      (entry : collapse-frontier-entry)) => :boolean
  (using (c cache :- collapse-frontier-cache)
    (let ((anc (collapse-frontier-entry-anchor-tok entry))
          (ch  (collapse-frontier-entry-ctx-hash entry)))
      (if (not (%ensure-frontier-cell! c anc ch))
        #f
        (let ((k (%frontier-key anc ch)))
          (let-values (((won? rev) (lazy-dep-claim-hydrating! c.graph k)))
            (if won?
              (lazy-dep-publish-ready! c.graph k rev entry)
              #f)))))))

;; ---------------------------------------------------------------------------
;; 4. Pillar 2 + Pillar 3: GPU-Overlapped Chase-Lev `WSDeque` Frontier Fan-Out
;; ---------------------------------------------------------------------------

;; Launch non-blocking speculative frontier pre-hydration across `N` Chase-Lev
;; `WSDeque` Actors while the exclusive Metal GPU verify ticket executes (`CP-1`,
;; `CP-2`, `CP-5`).
;;   - `anchor-specs`: vector/list of `(vector anchor-tok ctx-hash prev1 prev2)`
;;   - `probe-fn`: strictly READ-ONLY pure/isolated-scratch `(anchor-tok ctx-hash prev1 prev2) -> collapse-frontier-entry`
;; Returns `#t` if async Actors were dispatched, `#f` if fail-closed sync/empty.
(def (collapse-frontier-prefetch-async! (cache : collapse-frontier-cache)
                                        anchor-specs
                                        (probe-fn : :procedure)
                                        max-workers: (max-workers : :fixnum := 0))
  => :boolean
  (using (c cache :- collapse-frontier-cache)
    (collapse-frontier-await-prefetch! c)
    (let* ((svec (cond ((vector? anchor-specs) (:- anchor-specs :vector))
                       ((list? anchor-specs)   (list->vector anchor-specs))
                       (else (vector))))
           (n    (vector-length svec))
           (hprocs (fxmax 1 (##current-vm-processor-count)))
           (eff-w  (if (fx<= max-workers 0)
                     (fxmax 1 (actor-staging-worker-fanout (fxmax 1 n) hprocs 1 #f))
                     (fxmax 1 (fxmin (fxmax 1 n) max-workers))))
           (bdepth (current-commit-barrier-depth))
           (mode   (collapse-frontier-overlap-mode #t n eff-w bdepth)))
      (if (not (eq? mode 'actor-async-overlap))
        #f
        (begin
          ;; Pre-register frontier cells on caller thread BEFORE launching Actors
          ;; so copy-on-write topology snaps never race across workers.
          (let ((live '()))
            (do ((i 0 (fx+ i 1))) ((fx>= i n))
              (let* ((sp  (:- (vector-ref svec i) :vector))
                     (anc (:- (vector-ref sp 0) :fixnum))
                     (ch  (:- (vector-ref sp 1) :fixnum)))
                (when (%ensure-frontier-cell! c anc ch)
                  (let ((k (%frontier-key anc ch)))
                    (let-values (((hit? _v) (lazy-dep-try-ref c.graph k)))
                      (unless hit?
                        (set! live (cons sp live))))))))
            (let* ((lvec (list->vector (reverse live)))
                   (m    (vector-length lvec)))
              (if (fx= m 0)
                #f
                (let* ((w  (fxmax 1 (fxmin eff-w m)))
                       (g  c.graph)
                       (cb c.prefetch-cells-b)
                       (h  (default-ws-pool-submit-async!
                             w m
                             (lambda (_tid _scratch lo hi)
                               (let lp ((idx lo))
                                 (when (fx< idx hi)
                                   (let* ((sp  (:- (vector-ref lvec idx) :vector))
                                          (anc (:- (vector-ref sp 0) :fixnum))
                                          (ch  (:- (vector-ref sp 1) :fixnum))
                                          (p1  (:- (vector-ref sp 2) :fixnum))
                                          (p2  (:- (vector-ref sp 3) :fixnum))
                                          (k   (%frontier-key anc ch)))
                                     (let-values (((won? rev) (lazy-dep-claim-hydrating! g k)))
                                       (when won?
                                         (with-catch
                                           (lambda (_ex)
                                             (lazy-dep-abort-hydrating! g k rev))
                                           (lambda ()
                                             (let ((ent (probe-fn anc ch p1 p2)))
                                               (when (collapse-frontier-entry? ent)
                                                 (when (lazy-dep-publish-ready! g k rev ent)
                                                   (atomic-fxbox-fetch-add! cb 1 (memory-order relaxed))))))))))
                                   (lp (fx+ idx 1)))))
                             1)))
                  (atomic-box-set! c.pending-ws-b h (memory-order release))
                  (atomic-fxbox-fetch-add! c.prefetch-waves-b 1 (memory-order relaxed))
                  #t)))))))))

;; Await any in-flight GPU-prefill-overlapped disjoint corpus seeding (`PO-1`
;; Read-After-Write fence). Strictly idempotent (`~0.1 us` when `#f`).
(def (collapse-frontier-await-corpus-seed! (cache : collapse-frontier-cache)) => :void
  (using (c cache :- collapse-frontier-cache)
    (let ((h (atomic-box-swap! c.seed-ws-b #f (memory-order acquire-release))))
      (when (ws-async-handle? h)
        (ws-pool-await-async! (:- h ws-async-handle)))))
  (void))

(def (collapse-frontier-corpus-seed-sig-matches? (cache : collapse-frontier-cache)
                                                 (sig : :vector)) => :boolean
  (using (c cache :- collapse-frontier-cache)
    (let ((cur (atomic-box-ref c.seed-sig-b (memory-order acquire))))
      (and (vector? cur) (fx= (vector-length cur) 4)
           (fx= (vector-length sig) 4)
           (fx= (:- (vector-ref cur 0) :fixnum) (:- (vector-ref sig 0) :fixnum))
           (fx= (:- (vector-ref cur 1) :fixnum) (:- (vector-ref sig 1) :fixnum))
           (fx= (:- (vector-ref cur 2) :fixnum) (:- (vector-ref sig 2) :fixnum))
           (fx= (:- (vector-ref cur 3) :fixnum) (:- (vector-ref sig 3) :fixnum))))))

(def (collapse-frontier-clear-corpus-seed-sig! (cache : collapse-frontier-cache)) => :void
  (using (c cache :- collapse-frontier-cache)
    (atomic-box-set! c.seed-sig-b #f (memory-order release)))
  (void))

;; Launch GPU-prefill-overlapped Chase-Lev `WSDeque` disjoint corpus seeding (`PO-1`):
;; fans out `lane-thunks-vec` (4 strictly disjoint CPU corpus indexers) across
;; native Scheme Actors over ONE shared immutable `s32vector`, failing closed to
;; synchronous execution inside any `with-commit-barrier`!
(def (collapse-frontier-seed-corpus-async! (cache : collapse-frontier-cache)
                                           (n-toks : :fixnum)
                                           (sig : :vector)
                                           (lane-thunks-vec : :vector)
                                           max-workers: (max-workers : :fixnum := 0))
  => :boolean
  (using (c cache :- collapse-frontier-cache)
    (collapse-frontier-await-prefetch! c)
    (collapse-frontier-await-corpus-seed! c)
    (let* ((nl     (vector-length lane-thunks-vec))
           (hprocs (fxmax 1 (##current-vm-processor-count)))
           (eff-w  (if (fx<= max-workers 0)
                     (fxmax 1 (actor-staging-worker-fanout (fxmax 1 nl) hprocs 1 #f))
                     (fxmax 1 (fxmin (fxmax 1 nl) max-workers))))
           (bdepth (current-commit-barrier-depth))
           (mode   (collapse-corpus-seed-overlap-mode n-toks eff-w bdepth)))
      (atomic-box-set! c.seed-sig-b sig (memory-order release))
      (if (or (fx<= nl 0) (not (eq? mode 'actor-async-seed)))
        (begin
          (do ((i 0 (fx+ i 1))) ((fx>= i nl))
            (let ((th (vector-ref lane-thunks-vec i)))
              (when (procedure? th) (th))))
          #f)
        (let* ((w (fxmax 1 (fxmin eff-w nl)))
               (h (default-ws-pool-submit-async!
                    w nl
                    (lambda (_tid _scratch lo hi)
                      (let lp ((idx lo))
                        (when (fx< idx hi)
                          (let ((th (vector-ref lane-thunks-vec idx)))
                            (when (procedure? th)
                              (with-catch (lambda (_ex) (void)) th)))
                          (lp (fx+ idx 1)))))
                    1)))
          (atomic-box-set! c.seed-ws-b h (memory-order release))
          (atomic-fxbox-fetch-add! c.corpus-seeds-async-b 1 (memory-order relaxed))
          #t)))))

;; ---------------------------------------------------------------------------
;; 5. `CP-4`: Multi-Drafter Disjoint Branch Grafting (`0-ULP` GPU Verified)
;; ---------------------------------------------------------------------------

;; Graft ALL non-overlapping auxiliary `collapse-aux-branch` proposals into
;; spare slots `< df-cap` of the primary tree `(v-toks, v-pars, dn, dbr)`.
;; Strictly preserves `parent[0] = -1`, `0 <= parent[i] < i`, zero duplicate
;; `(parent, tok)` siblings, and `n <= df-cap`.
;; Returns `(values final-n final-br total-grafted-nodes)`.
(def (collapse-frontier-graft-multi-aux! (cache-opt : :t)
                                         (v-toks : :s32vector)
                                         (v-pars : :s32vector)
                                         (dn : :fixnum)
                                         (dbr : :fixnum)
                                         (branches : :list)
                                         (df-cap : :fixnum))
  (let lp ((xs branches) (cur-n dn) (cur-br dbr) (tot-g 0))
    (if (or (null? xs) (fx>= cur-n df-cap))
      (begin
        (when (and (collapse-frontier-cache? cache-opt) (fx> tot-g 0))
          (atomic-fxbox-fetch-add!
            (collapse-frontier-cache-multi-grafts-b (:- cache-opt collapse-frontier-cache))
            1 (memory-order relaxed)))
        (values cur-n cur-br tot-g))
      (let ((b (car xs)))
        (if (and (collapse-aux-branch? b)
                 (fx> (collapse-aux-branch-len (:- b collapse-aux-branch)) 1))
          (let ((br (:- b collapse-aux-branch)))
            (let-values (((hn hbr gn)
                          (dflash-graft-aux-branch!
                            v-toks v-pars cur-n cur-br
                            (collapse-aux-branch-toks br)
                            (collapse-aux-branch-pars br)
                            (collapse-aux-branch-len br)
                            df-cap)))
              (lp (cdr xs) hn hbr (fx+ tot-g gn))))
          (lp (cdr xs) cur-n cur-br tot-g))))))

;; Zero-GPU pure-linear Spine-Tip extension from auxiliary drafters (`Trace-JIT`,
;; `Suffix-Automaton`, `Episode-Cache`): strictly enforces `branches == 0` and
;; exact linear prefix match over `0 .. cur-n - 1`, staying on `gdn-ro = 1`.
(def (collapse-extend-linear-spine-from-aux!
       (cache : collapse-frontier-cache)
       (v-toks : :s32vector) (v-pars : :s32vector)
       (cur-n : :fixnum)
       (aux-branches : :list)
       (verify-cap : :fixnum)
       (min-match-len : :fixnum := 0)) => :fixnum
  (if (or (fx< cur-n 2) (fx>= cur-n verify-cap) (null? aux-branches))
    cur-n
    (let ((best-b #f) (best-add 0))
      (for-each
        (lambda (br)
          (when (collapse-aux-branch? br)
            (using (b br :- collapse-aux-branch)
              (when (and (fx= b.branches 0) (fx> b.len cur-n)
                         (fx>= b.match-len min-match-len)
                         (s32vector? b.toks) (s32vector? b.pars)
                         (fx>= (s32vector-length b.toks) b.len)
                         (fx>= (s32vector-length b.pars) b.len))
                (let ((ok? (let lp ((i 0))
                             (cond
                               ((fx>= i b.len) #t)
                               ((not (fx= (s32vector-ref b.pars i) (fx- i 1))) #f)
                               ((and (fx< i cur-n)
                                     (not (fx= (s32vector-ref b.toks i) (s32vector-ref v-toks i))))
                                #f)
                               (else (lp (fx+ i 1)))))))
                  (let ((add (overram-linear-spine-tip-extend-count b.branches b.len cur-n verify-cap ok?)))
                    (when (fx> add best-add)
                      (set! best-add add)
                      (set! best-b b))))))))
        aux-branches)
      (if (and best-b (fx> best-add 0))
        (using (b best-b :- collapse-aux-branch)
          (do ((i 0 (fx+ i 1))) ((fx>= i best-add))
            (let ((dst (fx+ cur-n i)))
              (s32vector-set! v-toks dst (s32vector-ref b.toks dst))
              (s32vector-set! v-pars dst (fx- dst 1))))
          (atomic-fxbox-fetch-add! (collapse-frontier-cache-multi-grafts-b cache) 1 (memory-order relaxed))
          (fx+ cur-n best-add))
        cur-n))))

;; ---------------------------------------------------------------------------
;; 6. Telemetry & POO Prototype Facade
;; ---------------------------------------------------------------------------

(def (collapse-frontier-cache-stats (cache : collapse-frontier-cache)) => :list
  (using (c cache :- collapse-frontier-cache)
    (append
      (list (cons 'name c.name)
            (cons 'active-cells (atomic-fxbox-ref c.active-cells-b (memory-order acquire)))
            (cons 'gov-hits (atomic-fxbox-ref c.gov-hits-b (memory-order acquire)))
            (cons 'frontier-hits (atomic-fxbox-ref c.frontier-hits-b (memory-order acquire)))
            (cons 'frontier-misses (atomic-fxbox-ref c.frontier-misses-b (memory-order acquire)))
            (cons 'prefetch-waves (atomic-fxbox-ref c.prefetch-waves-b (memory-order acquire)))
            (cons 'prefetch-cells (atomic-fxbox-ref c.prefetch-cells-b (memory-order acquire)))
            (cons 'corpus-seeds-async (atomic-fxbox-ref c.corpus-seeds-async-b (memory-order acquire)))
            (cons 'multi-grafts (atomic-fxbox-ref c.multi-grafts-b (memory-order acquire)))
            (cons 'corpus-patches (atomic-fxbox-ref c.corpus-patches-b (memory-order acquire)))
            (cons 'regime-patches (atomic-fxbox-ref c.regime-patches-b (memory-order acquire))))
      (lazy-dep-graph-stats c.graph))))

(.def (CollapseFrontierCache. self [])
  feature-name:        'epistemic-collapse-frontier-cache
  implementation-name: 'poo-lazy-dep-graph-actor-overlapped-frontier-cache
  zero-ulp-exact?:     #t
  .create:             create-collapse-frontier-cache
  .governance-snap:    collapse-frontier-cache-governance-snap
  .patch-regime!:      collapse-frontier-cache-patch-regime!
  .patch-corpus!:      collapse-frontier-cache-patch-corpus!
  .try-ref:            collapse-frontier-try-ref
  .prefetch-async!:    collapse-frontier-prefetch-async!
  .await-prefetch!:    collapse-frontier-await-prefetch!
  .graft-multi-aux!:   collapse-frontier-graft-multi-aux!
  .stats:              collapse-frontier-cache-stats)

(force-object CollapseFrontierCache.)

(def (collapse-frontier-cache-sealed?) => :boolean
  (if (object? CollapseFrontierCache.) #t #f))
