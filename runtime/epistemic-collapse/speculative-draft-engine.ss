;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority DecodeEngine Speculative Draft Coordinator, Borrow-Fenced
;;; Native Resource Lease Slot, Closed-Set L2 Ranker Owner, Lock-Free Lineage
;;; Scratch Pool, and Finite-Guarded Adaptive Drafting Policies
;;; (`runtime/epistemic-collapse/speculative-draft-engine.ss`).
;;;
;;; Architectural invariants:
;;;   - Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`), ZERO C/FFI
;;;     imports, ZERO raw unguarded mutexes (`(only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)` only),
;;;     ZERO `Any`/`:t` types.
;;;   - Borrow-fenced `spec-lease-slot`: every swap, clear, or close drains all
;;;     inflight borrows to zero via Completion barrier before exact-once
;;;     resource teardown (eliminating Use-After-Free, double-destroy, and
;;;     concurrent-swap leaks).
;;;   - Wait-free atomic acquire reads on active provider & lookahead hook with
;;;     monotonic generation-fenced unregistration and exact-once atomic close.
;;;   - Strict finite-flonum guards on adaptive confidence pruning and latency
;;;     cost-ratio EWMA updates, plus bounded window/cooldown transitions.

(import :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator)

(export +spec-draft-scratch-slots+
        +spec-draft-min-cost-bp+
        +spec-draft-max-cost-bp+
        (struct-out draft-provider)
        (struct-out spec-lease-slot)
        (struct-out speculative-draft-coordinator)
        create-spec-lease-slot
        spec-lease-slot-active?
        spec-lease-slot-closed?
        spec-lease-slot-gen
        spec-lease-slot-with-borrow
        spec-lease-slot-ensure-borrow!
        spec-lease-slot-ensure-ref!
        spec-lease-slot-swap!
        spec-lease-slot-clear!
        spec-lease-slot-close!
        create-speculative-draft-coordinator
        spec-draft-coordinator-closed?
        spec-draft-coordinator-close!
        spec-draft-provider-gen
        spec-draft-register-endogenous-provider!
        spec-draft-unregister-endogenous-provider!
        spec-draft-active-endogenous-provider
        spec-draft-register-lookahead-hook!
        spec-draft-unregister-lookahead-hook!
        spec-draft-fire-lookahead!
        spec-draft-observe-verified-token!
        spec-draft-rank-closed-set-in-place!
        spec-draft-with-scratch-slot
        spec-draft-scratch-active-count
        spec-draft-compatible?
        spec-draft-adaptive-topk-branch-k
        spec-draft-adaptive-window-step
        spec-draft-compute-cost-bp
        spec-draft-update-ewma-ms
        spec-draft-vsync-width-cap
        spec-draft-cold-novelty-bypass?
        spec-draft-salvage-rejected-suffix-zero-ulp
        spec-draft-record-metric!
        spec-draft-telemetry
        spec-draft-reset-metrics!
        SpeculativeDraftCoordinator.)

(def +spec-draft-scratch-slots+ 8)
(def +spec-draft-min-cost-bp+   800)
(def +spec-draft-max-cost-bp+   8500)

;; Pluggable speculative frontier provider descriptor (Shannon Predictive Entropy Law:
;; purged co-resident external draft models and serial self-spec top-K trees are forbidden).
(defstruct draft-provider
  ((id         : :symbol)
   (kind       : :symbol)      ;; 'symbolic-dfa | 'lineage | 'mtp | 'endogenous | 'eagle3 | 'dflash
   (propose-fn : :procedure))  ;; (st req cur-pos max-w max-b f) -> (values nb drafted)
  final: #t)

(def (%spec-draft-provider-kind-admissible? (k : :symbol)) => :boolean
  (and (memq k '(symbolic-dfa lineage mtp endogenous eagle3 dflash)) #t))

;; =========================================================================
;; 1. Borrow-Fenced Drain-Before-Destroy Native Resource Lease Slot
;; =========================================================================

(defstruct %spec-lease-entry
  (resource
   (inflight : :fixnum)
   (closing? : :boolean)
   drained-compl
   destroyed-b
   destroy-fn
   (gen : :fixnum))
  final: #t)

(defstruct spec-lease-slot
  (mu
   init-mu
   current
   gen-box
   active-flag-box
   closed-b)
  final: #t)

(def (create-spec-lease-slot (label : :symbol := 'spec-lease-slot))
  => spec-lease-slot
  (make-spec-lease-slot
    (make-completion-fifo-gate label)
    (make-completion-fifo-gate 'spec-lease-slot-init)
    #f
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (spec-lease-slot-active? (slot : spec-lease-slot)) => :boolean
  (not (fx= (atomic-fxbox-ref (spec-lease-slot-active-flag-box slot) (memory-order acquire)) 0)))

(def (spec-lease-slot-closed? (slot : spec-lease-slot)) => :boolean
  (not (fx= (atomic-fxbox-ref (spec-lease-slot-closed-b slot) (memory-order acquire)) 0)))

(def (spec-lease-slot-gen (slot : spec-lease-slot)) => :fixnum
  (atomic-fxbox-ref (spec-lease-slot-gen-box slot) (memory-order acquire)))

(def (%spec-lease-destroy-entry-exact-once! (ent : %spec-lease-entry)) => :void
  (using (e ent :- %spec-lease-entry)
    (when (fx= (atomic-fxbox-compare-and-swap! e.destroyed-b 0 1 (memory-order acquire-release)) 0)
      (let ((dfn e.destroy-fn))
        (when (procedure? dfn)
          (dfn e.resource)))))
  (void))

(def (%spec-lease-drain-and-destroy! ent) => :void
  (when (%spec-lease-entry? ent)
    (let ((e (:- ent %spec-lease-entry)))
      (completion-wait! (%spec-lease-entry-drained-compl e))
      (%spec-lease-destroy-entry-exact-once! e)))
  (void))

(def (%spec-lease-release-borrow! (slot : spec-lease-slot) (ent : %spec-lease-entry)) => :void
  (with-completion-fifo-gate (spec-lease-slot-mu slot)
    (using (e ent :- %spec-lease-entry)
      (let ((rem (fxmax 0 (fx- e.inflight 1))))
        (set! e.inflight rem)
        (when (and e.closing? (fx= rem 0))
          (completion-try-post! e.drained-compl #t)))))
  (void))

(def (%spec-lease-try-borrow-locked! (slot : spec-lease-slot))
  (if (spec-lease-slot-closed? slot)
    #f
    (let ((cur (spec-lease-slot-current slot)))
      (if (and (%spec-lease-entry? cur)
               (not (%spec-lease-entry-closing? (:- cur %spec-lease-entry))))
        (let ((e (:- cur %spec-lease-entry)))
          (set! (%spec-lease-entry-inflight e) (fx+ (%spec-lease-entry-inflight e) 1))
          e)
        #f))))

(def (%spec-lease-run-borrowed (slot : spec-lease-slot) (e : %spec-lease-entry) (proc : :procedure))
  (try
    (proc (%spec-lease-entry-resource e))
    (finally
      (%spec-lease-release-borrow! slot e))))

;; Acquire a scoped borrow on the active resource; invokes `(proc resource)`
;; outside `slot.mu` and guarantees inflight release on both normal return and
;; exception unwind. Invokes `(fallback-fn)` if slot is empty, closing, or closed.
(def (spec-lease-slot-with-borrow (slot : spec-lease-slot)
                                  (proc : :procedure)
                                  (fallback-fn : :procedure))
  (if (or (spec-lease-slot-closed? slot) (not (spec-lease-slot-active? slot)))
    (fallback-fn)
    (let ((ent (with-completion-fifo-gate (spec-lease-slot-mu slot)
                 (%spec-lease-try-borrow-locked! slot))))
      (if ent
        (%spec-lease-run-borrowed slot (:- ent %spec-lease-entry) proc)
        (fallback-fn)))))

;; Ensure a live entry exists (initializing once via `factory-fn` under `init-mu`
;; if absent), acquire an inflight borrow, run `(proc resource)` outside locks,
;; and release the borrow on exit. Fail-closed calls `(fallback-fn)` when closed.
(def (spec-lease-slot-ensure-borrow! (slot : spec-lease-slot)
                                     (factory-fn : :procedure)
                                     (destroy-fn : :procedure)
                                     (proc : :procedure)
                                     (fallback-fn : :procedure))
  (if (spec-lease-slot-closed? slot)
    (fallback-fn)
    (let ((fast-ent (with-completion-fifo-gate (spec-lease-slot-mu slot)
                      (%spec-lease-try-borrow-locked! slot))))
      (if fast-ent
        (%spec-lease-run-borrowed slot (:- fast-ent %spec-lease-entry) proc)
        (let ((ent
               (with-completion-fifo-gate (spec-lease-slot-init-mu slot)
                 (let ((retry (with-completion-fifo-gate (spec-lease-slot-mu slot)
                                (%spec-lease-try-borrow-locked! slot))))
                   (cond
                     (retry retry)
                     ((spec-lease-slot-closed? slot) #f)
                     (else
                      (let ((fresh (factory-fn)))
                        (if (not fresh)
                          #f
                          (let ((installed
                                 (with-completion-fifo-gate (spec-lease-slot-mu slot)
                                   (if (spec-lease-slot-closed? slot)
                                     #f
                                     (let ((cur (%spec-lease-try-borrow-locked! slot)))
                                       (if cur
                                         (cons 'existing cur)
                                         (let* ((ng (fx+ (atomic-fxbox-fetch-add!
                                                           (spec-lease-slot-gen-box slot)
                                                           1 (memory-order acquire-release))
                                                         1))
                                                (ne (make-%spec-lease-entry
                                                      fresh 1 #f
                                                      (make-completion 'spec-lease-drain)
                                                      (make-atomic-fxbox 0)
                                                      destroy-fn ng)))
                                           (spec-lease-slot-current-set! slot ne)
                                           (atomic-fxbox-set!
                                             (spec-lease-slot-active-flag-box slot)
                                             1 (memory-order release))
                                           (cons 'fresh ne))))))))
                            (cond
                              ((not installed) (destroy-fn fresh) #f)
                              ((eq? (car installed) 'existing) (destroy-fn fresh) (cdr installed))
                              (else (cdr installed))))))))))))
          (if ent
            (%spec-lease-run-borrowed slot (:- ent %spec-lease-entry) proc)
            (fallback-fn)))))))

;; Ensure a live entry exists and return its resource reference (for callers
;; inspecting or reusing a lazily created handle). Returns `#f` if closed.
(def (spec-lease-slot-ensure-ref! (slot : spec-lease-slot)
                                  (factory-fn : :procedure)
                                  (destroy-fn : :procedure))
  (spec-lease-slot-ensure-borrow! slot factory-fn destroy-fn (lambda (res) res) (lambda () #f)))

;; Atomically install `new-resource`, drain any displaced generation to
;; `inflight == 0`, and destroy the displaced generation exact-once.
;; Returns the new positive generation, or `0` if slot is already closed (in
;; which case `new-resource` is immediately destroyed via `new-destroy-fn`).
(def (spec-lease-slot-swap! (slot : spec-lease-slot)
                            new-resource
                            (new-destroy-fn : :procedure))
  => :fixnum
  (let-values (((gen old-ent reject?)
                (with-completion-fifo-gate (spec-lease-slot-mu slot)
                  (if (spec-lease-slot-closed? slot)
                    (values 0 #f #t)
                    (let* ((old (spec-lease-slot-current slot))
                           (ng  (fx+ (atomic-fxbox-fetch-add!
                                       (spec-lease-slot-gen-box slot)
                                       1 (memory-order acquire-release))
                                     1))
                           (ne  (if new-resource
                                  (make-%spec-lease-entry
                                    new-resource 0 #f
                                    (make-completion 'spec-lease-drain)
                                    (make-atomic-fxbox 0)
                                    new-destroy-fn ng)
                                  #f)))
                      (spec-lease-slot-current-set! slot ne)
                      (atomic-fxbox-set! (spec-lease-slot-active-flag-box slot)
                                         (if ne 1 0) (memory-order release))
                      (when (%spec-lease-entry? old)
                        (let ((oe (:- old %spec-lease-entry)))
                          (set! (%spec-lease-entry-closing? oe) #t)
                          (when (fx= (%spec-lease-entry-inflight oe) 0)
                            (completion-try-post! (%spec-lease-entry-drained-compl oe) #t))))
                      (values ng old #f))))))
    (when reject?
      (when new-resource
        (new-destroy-fn new-resource)))
    (%spec-lease-drain-and-destroy! old-ent)
    (:- gen :fixnum)))

;; Atomically clear active resource, drain inflight borrows to zero, and destroy
;; exact-once. Returns the cleared generation (or `0` if slot was empty).
(def (spec-lease-slot-clear! (slot : spec-lease-slot)) => :fixnum
  (let-values (((old-gen old-ent)
                (with-completion-fifo-gate (spec-lease-slot-mu slot)
                  (let ((old (spec-lease-slot-current slot)))
                    (if (not (%spec-lease-entry? old))
                      (begin
                        (atomic-fxbox-set! (spec-lease-slot-active-flag-box slot) 0 (memory-order release))
                        (values 0 #f))
                      (let ((oe (:- old %spec-lease-entry)))
                        (spec-lease-slot-current-set! slot #f)
                        (atomic-fxbox-set! (spec-lease-slot-active-flag-box slot) 0 (memory-order release))
                        (atomic-fxbox-fetch-add! (spec-lease-slot-gen-box slot) 1 (memory-order acquire-release))
                        (set! (%spec-lease-entry-closing? oe) #t)
                        (when (fx= (%spec-lease-entry-inflight oe) 0)
                          (completion-try-post! (%spec-lease-entry-drained-compl oe) #t))
                        (values (%spec-lease-entry-gen oe) oe)))))))
    (%spec-lease-drain-and-destroy! old-ent)
    (:- old-gen :fixnum)))

;; Exact-once permanent close fence draining any active resource before destroy.
(def (spec-lease-slot-close! (slot : spec-lease-slot)) => :boolean
  (if (not (fx= (atomic-fxbox-compare-and-swap!
                  (spec-lease-slot-closed-b slot) 0 1 (memory-order acquire-release))
                0))
    #f
    (begin
      (spec-lease-slot-clear! slot)
      #t)))

;; =========================================================================
;; 2. Pure Finite-Guarded Adaptive Drafting Policies
;; =========================================================================

;; Fail-closed target/draft model vocab and EOS compatibility predicate.
(def (spec-draft-compatible? (target-vocab : :fixnum) (draft-vocab : :fixnum)
                             (target-eos : :fixnum) (draft-eos : :fixnum))
  => :boolean
  (and (fx> target-vocab 0)
       (fx= draft-vocab target-vocab)
       (or (fx< target-eos 0)
           (fx< draft-eos 0)
           (fx= draft-eos target-eos))))

;; Confidence-adaptive root branch pruning with fail-closed non-finite guard.
(def (spec-draft-adaptive-topk-branch-k (max-b : :fixnum) (p0 : :flonum)
                                        (p-mid : :flonum := 0.30)
                                        (p-hi : :flonum := 0.55))
  => :fixnum
  (cond
    ((fx<= max-b 1) 1)
    ((or (not (finite? p0)) (not (finite? p-mid)) (not (finite? p-hi))) 1)
    ((>= p0 p-hi) 1)
    ((>= p0 p-mid) (fxmin 2 max-b))
    (else max-b)))

;; Bounded cost-aware adaptive draft window & cooldown recovery probe step.
(def (spec-draft-adaptive-window-step (max-w : :fixnum) (probe-w : :fixnum)
                                      (cooldown-max : :fixnum) (cooldown : :fixnum)
                                      (acc-bp : :fixnum) (cost-bp : :fixnum)
                                      (just-exited? : :boolean))
  (let* ((cd-max (fxmax 1 cooldown-max))
         (cd     (fxmin cd-max (fxmax 0 cooldown)))
         (pr-w   (fxmax 1 probe-w))
         (acc    (fxmin 10000 (fxmax 0 acc-bp)))
         (cost   (fxmin 10000 (fxmax 0 cost-bp))))
    (cond
      ((fx<= max-w 0) (values 0 0))
      ((fx> cd 0) (values 0 (fx- cd 1)))
      (just-exited? (values (fxmin pr-w max-w) 0))
      ((fx< acc cost) (values 0 cd-max))
      ((fx>= acc (fx+ cost 2500)) (values max-w 0))
      (else (values (fxmin (fxmax 1 (fxquotient max-w 2)) max-w) 0)))))

;; Finite-guarded latency cost ratio in basis points clamped to [800..8500].
(def (spec-draft-compute-cost-bp (draft-step-ms : :flonum) (target-wave-ms : :flonum))
  => :fixnum
  (if (or (not (finite? draft-step-ms))
          (not (finite? target-wave-ms))
          (<= draft-step-ms 0.0)
          (<= target-wave-ms 0.0))
    +spec-draft-max-cost-bp+
    (let ((ratio (/ (* 10000.0 draft-step-ms) (max 1.0 target-wave-ms))))
      (if (not (finite? ratio))
        +spec-draft-max-cost-bp+
        (fxmax +spec-draft-min-cost-bp+
               (fxmin +spec-draft-max-cost-bp+
                      (inexact->exact (round ratio))))))))

;; Finite-guarded EWMA update preserving prior finite estimate on NaN/Inf/<=0.
(def (spec-draft-update-ewma-ms (prev-ms : :flonum) (obs-ms : :flonum)
                                (alpha : :flonum := 0.3))
  => :flonum
  (let ((base (if (and (finite? prev-ms) (> prev-ms 0.0)) prev-ms 1.0)))
    (if (and (finite? obs-ms) (> obs-ms 0.0) (finite? alpha) (> alpha 0.0) (<= alpha 1.0))
      (:- (+ (* (- 1.0 alpha) base) (* alpha obs-ms)) :flonum)
      base)))

;; Dual-constraint VSync tree-width clamp delegating to `std/algorithms/pareto-overlap-model`.
(def (spec-draft-vsync-width-cap (req-w : :fixnum) (per-tok-us : :fixnum := 90)) => :fixnum
  (if (fx<= req-w 0)
    0
    (vsync-tree-width-clamp req-w (fxmax 1 per-tok-us))))

;; Cold-novelty fast-bypass predicate delegating to `std/algorithms/epistemic-governor`.
(def (spec-draft-cold-novelty-bypass? (has-dfa? : :boolean)
                                      (fingerprint-known? : :boolean)
                                      (recent-nsr-pct : :fixnum)) => :boolean
  (cold-novelty-fast-bypass? fingerprint-known? has-dfa? recent-nsr-pct))

;; =========================================================================
;; 3. Authoritative Speculative Draft Coordinator & Lock-Free Scratch Pool
;; =========================================================================

(def +metric-count+ 15)
(def +m-sym-dfa-hits+    0)
(def +m-sym-dfa-toks+    1)
(def +m-lineage-hits+    2)
(def +m-endogenous-hits+ 3)
(def +m-mtp-hits+        4)
(def +m-root-fallbacks+  5)
(def +m-drafted-nodes+   6)
(def +m-lookahead-fires+ 7)
(def +m-scratch-waves+   8)
(def +m-iso-branches+    9)
(def +m-hot-salvages+    10)
(def +m-closed-l2-hits+  11)
(def +m-cold-bypasses+   12)
(def +m-l2-hits+         13)
(def +m-l2-tries+        14)

(defstruct speculative-draft-coordinator
  (reg-mu
   ext-provider-box
   ext-provider-gen-box
   lookahead-hook-box
   ranker-mu
   l2-ranker
   scratch-pool
   scratch-cursor
   closed-b
   metrics)
  final: #t)

(def (%make-metric-vec)
  (let ((v (make-vector +metric-count+ #f)))
    (let lp ((i 0))
      (when (fx< i +metric-count+)
        (vector-set! v i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    v))

(def (%metric-add! (coord : speculative-draft-coordinator) (idx : :fixnum) (delta : :fixnum)) => :void
  (atomic-fxbox-fetch-add!
    (vector-ref (speculative-draft-coordinator-metrics coord) idx)
    delta (memory-order relaxed))
  (void))

(def (%metric-ref (coord : speculative-draft-coordinator) (idx : :fixnum)) => :fixnum
  (atomic-fxbox-ref
    (vector-ref (speculative-draft-coordinator-metrics coord) idx)
    (memory-order acquire)))

(def (%make-scratch-slot-pool)
  (let ((v (make-vector +spec-draft-scratch-slots+ #f)))
    (let lp ((i 0))
      (when (fx< i +spec-draft-scratch-slots+)
        (vector-set! v i
          (vector (make-atomic-fxbox 0)
                  (lineage-pool-make-scratch)
                  (make-s32vector 32 0)
                  (make-u32vector 4 0)))
        (lp (fx+ i 1))))
    v))

(def (create-speculative-draft-coordinator) => speculative-draft-coordinator
  (make-speculative-draft-coordinator
    (make-completion-fifo-gate 'spec-draft-coordinator-reg)
    (make-atomic-box #f)
    (make-atomic-fxbox 0)
    (make-atomic-box #f)
    (make-completion-fifo-gate 'spec-draft-l2-ranker)
    (make-latent-propagator-core 32 512 #f)
    (%make-scratch-slot-pool)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (%make-metric-vec)))

(def (spec-draft-coordinator-closed? (coord : speculative-draft-coordinator)) => :boolean
  (not (fx= (atomic-fxbox-ref (speculative-draft-coordinator-closed-b coord) (memory-order acquire)) 0)))

;; Exact-once close fence clearing registered provider and lookahead hook.
(def (spec-draft-coordinator-close! (coord : speculative-draft-coordinator)) => :boolean
  (if (not (fx= (atomic-fxbox-compare-and-swap!
                  (speculative-draft-coordinator-closed-b coord) 0 1 (memory-order acquire-release))
                0))
    #f
    (begin
      (with-completion-fifo-gate (speculative-draft-coordinator-reg-mu coord)
        (atomic-box-set! (speculative-draft-coordinator-ext-provider-box coord) #f (memory-order release))
        (atomic-box-set! (speculative-draft-coordinator-lookahead-hook-box coord) #f (memory-order release))
        (atomic-fxbox-fetch-add! (speculative-draft-coordinator-ext-provider-gen-box coord)
                                 1 (memory-order acquire-release)))
      #t)))

(def (spec-draft-provider-gen (coord : speculative-draft-coordinator)) => :fixnum
  (atomic-fxbox-ref (speculative-draft-coordinator-ext-provider-gen-box coord) (memory-order acquire)))

;; Register endogenous draft provider, advancing monotonic generation.
;; Fail-closed: returns `0` if coordinator is closed or `prov.kind` is an
;; inadmissible kind (not in `symbolic-dfa|lineage|mtp|endogenous|eagle3|dflash`).
(def (spec-draft-register-endogenous-provider! (coord : speculative-draft-coordinator)
                                               (prov : draft-provider))
  => :fixnum
  (if (or (spec-draft-coordinator-closed? coord)
          (not (%spec-draft-provider-kind-admissible? (draft-provider-kind prov))))
    0
    (:-
      (with-completion-fifo-gate (speculative-draft-coordinator-reg-mu coord)
        (if (spec-draft-coordinator-closed? coord)
          0
          (let ((ng (fx+ (atomic-fxbox-fetch-add!
                           (speculative-draft-coordinator-ext-provider-gen-box coord)
                           1 (memory-order acquire-release))
                         1)))
            (atomic-box-set! (speculative-draft-coordinator-ext-provider-box coord)
                             prov (memory-order release))
            ng)))
      :fixnum)))

;; Unregister endogenous draft provider. When `expected-gen >= 0`, clears strictly
;; if the active generation equals `expected-gen` (stale unregisters are no-ops).
(def (spec-draft-unregister-endogenous-provider! (coord : speculative-draft-coordinator)
                                                 (expected-gen : :fixnum := -1))
  => :boolean
  (:-
    (with-completion-fifo-gate (speculative-draft-coordinator-reg-mu coord)
      (let ((cur-gen (atomic-fxbox-ref (speculative-draft-coordinator-ext-provider-gen-box coord)
                                       (memory-order acquire)))
            (cur-p   (atomic-box-ref (speculative-draft-coordinator-ext-provider-box coord)
                                     (memory-order acquire))))
        (if (and cur-p (or (fx< expected-gen 0) (fx= cur-gen expected-gen)))
          (begin
            (atomic-box-set! (speculative-draft-coordinator-ext-provider-box coord)
                             #f (memory-order release))
            #t)
          #f)))
    :boolean))

;; Wait-free acquire read of the currently registered endogenous draft provider.
(def (spec-draft-active-endogenous-provider (coord : speculative-draft-coordinator))
  (if (spec-draft-coordinator-closed? coord)
    #f
    (atomic-box-ref (speculative-draft-coordinator-ext-provider-box coord) (memory-order acquire))))

(def (spec-draft-register-lookahead-hook! (coord : speculative-draft-coordinator)
                                          (fn : :procedure))
  => :boolean
  (if (spec-draft-coordinator-closed? coord)
    #f
    (:-
      (with-completion-fifo-gate (speculative-draft-coordinator-reg-mu coord)
        (if (spec-draft-coordinator-closed? coord)
          #f
          (begin
            (atomic-box-set! (speculative-draft-coordinator-lookahead-hook-box coord)
                             fn (memory-order release))
            #t)))
      :boolean)))

(def (spec-draft-unregister-lookahead-hook! (coord : speculative-draft-coordinator)) => :void
  (with-completion-fifo-gate (speculative-draft-coordinator-reg-mu coord)
    (atomic-box-set! (speculative-draft-coordinator-lookahead-hook-box coord)
                     #f (memory-order release)))
  (void))

(def (spec-draft-fire-lookahead! (coord : speculative-draft-coordinator)
                                 frontier (drafted : :fixnum) (prov-id : :symbol))
  => :void
  (when (and (fx> drafted 0) (not (spec-draft-coordinator-closed? coord)))
    (let ((hk (atomic-box-ref (speculative-draft-coordinator-lookahead-hook-box coord)
                              (memory-order acquire))))
      (when (procedure? hk)
        (%metric-add! coord +m-lookahead-fires+ 1)
        (hk frontier drafted prov-id))))
  (void))

;; Unwind-safe verified token observation into the P-Core L2 closed-set ranker.
(def (spec-draft-observe-verified-token! (coord : speculative-draft-coordinator)
                                         (tok-id : :fixnum)
                                         (proposed-hit? : :boolean := #f)
                                         (was-closed-set-try? : :boolean := #f))
  => :void
  (unless (spec-draft-coordinator-closed? coord)
    (when was-closed-set-try?
      (%metric-add! coord +m-l2-tries+ 1)
      (when proposed-hit?
        (%metric-add! coord +m-l2-hits+ 1)))
    (when (fx>= tok-id 0)
      (with-completion-fifo-gate (speculative-draft-coordinator-ranker-mu coord)
        (unless (spec-draft-coordinator-closed? coord)
          (latent-propagator-observe-verified!
            (speculative-draft-coordinator-l2-ranker coord) tok-id #f 0)))))
  (void))

;; Rank `2 <= deg <= 16` closed legal candidates in-place under online break-even
;; admission, using unwind-safe locking over the owned L2 micro-propagator.
(def (spec-draft-rank-closed-set-in-place! (coord : speculative-draft-coordinator)
                                           (bbuf : :s32vector) (deg : :fixnum))
  => :boolean
  (if (spec-draft-coordinator-closed? coord)
    #f
    (let ((hits  (%metric-ref coord +m-l2-hits+))
          (tries (%metric-ref coord +m-l2-tries+)))
      (if (and (fx>= deg 2) (fx<= deg 16)
               (or (fx< tries 4) (closed-set-ranker-admitted? hits tries 16000 15)))
        (let ((best-tok
               (:-
                 (with-completion-fifo-gate (speculative-draft-coordinator-ranker-mu coord)
                   (if (spec-draft-coordinator-closed? coord)
                     -1
                     (let-values (((bt _top _sec)
                                   (latent-propagator-rank-closed-set
                                     (speculative-draft-coordinator-l2-ranker coord)
                                     bbuf deg 0.0 1)))
                       bt)))
                 :fixnum)))
          (when (fx>= best-tok 0)
            (let lp ((i 0))
              (when (fx< i deg)
                (if (fx= (s32vector-ref bbuf i) best-tok)
                  (when (fx> i 0)
                    (let ((t0 (s32vector-ref bbuf 0)))
                      (s32vector-set! bbuf 0 best-tok)
                      (s32vector-set! bbuf i t0)))
                  (lp (fx+ i 1))))))
          (%metric-add! coord +m-closed-l2-hits+ 1)
          #t)
        #f))))

;; Unwind-safe lock-free CAS checkout of a reusable lineage scratch slot.
(def (spec-draft-with-scratch-slot (coord : speculative-draft-coordinator)
                                   (proc : :procedure))
  (let* ((pool  (speculative-draft-coordinator-scratch-pool coord))
         (start (fxand (atomic-fxbox-fetch-add!
                         (speculative-draft-coordinator-scratch-cursor coord)
                         1 (memory-order relaxed))
                       7)))
    (let-values (((sidx scratch btoks blens)
                  (let lp ((off 0))
                    (if (fx>= off +spec-draft-scratch-slots+)
                      (values -1 (lineage-pool-make-scratch) (make-s32vector 32 0) (make-u32vector 4 0))
                      (let* ((idx  (fxand (fx+ start off) 7))
                             (slot (vector-ref pool idx))
                             (busy (vector-ref slot 0)))
                        (if (fx= (atomic-fxbox-compare-and-swap!
                                   busy 0 1 (memory-order acquire-release))
                                 0)
                          (values idx (vector-ref slot 1) (vector-ref slot 2) (vector-ref slot 3))
                          (lp (fx+ off 1))))))))
      (try
        (proc scratch btoks blens)
        (finally
          (when (and (fx>= sidx 0) (fx< sidx +spec-draft-scratch-slots+))
            (atomic-fxbox-set! (vector-ref (vector-ref pool sidx) 0) 0 (memory-order release))))))))

(def (spec-draft-scratch-active-count (coord : speculative-draft-coordinator)) => :fixnum
  (let ((pool (speculative-draft-coordinator-scratch-pool coord)))
    (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
      => :fixnum
      (if (fx>= i +spec-draft-scratch-slots+)
        acc
        (let ((b (atomic-fxbox-ref (vector-ref (vector-ref pool i) 0) (memory-order acquire))))
          (lp (fx+ i 1) (if (fx= b 0) acc (fx+ acc 1))))))))

;; Lossless hot-suffix salvage over rejected speculative waves.
(def (spec-draft-salvage-rejected-suffix-zero-ulp (coord : speculative-draft-coordinator)
                                                  (draft-tokens : :list)
                                                  (reject-idx : :fixnum)
                                                  (target-tok : :fixnum)
                                                  (spine-pos-before : :fixnum)
                                                  (anchor-pos : :fixnum)
                                                  (max-seq : :fixnum)
                                                  (max-graft : :fixnum := 8)
                                                  (wave-epoch : :fixnum := 0))
  (let* ((rec  (capture-hot-suffix draft-tokens reject-idx target-tok spine-pos-before wave-epoch))
         (plan (plan-hot-suffix-graft rec anchor-pos max-seq max-graft #t #f 0.95 #f 0)))
    (when (fx> (salvage-graft-plan-draft-steps-saved plan) 0)
      (%metric-add! coord +m-hot-salvages+ 1))
    plan))

(def (spec-draft-record-metric! (coord : speculative-draft-coordinator)
                                (metric : :symbol) (delta : :fixnum := 1))
  => :void
  (let ((idx
         (case metric
           ((symbolic-dfa-hits)      +m-sym-dfa-hits+)
           ((symbolic-dfa-tokens)    +m-sym-dfa-toks+)
           ((lineage-hits)           +m-lineage-hits+)
           ((endogenous-hits)        +m-endogenous-hits+)
           ((mtp-hits)               +m-mtp-hits+)
           ((root-fallbacks)         +m-root-fallbacks+)
           ((drafted-nodes)          +m-drafted-nodes+)
           ((lineage-scratch-waves)  +m-scratch-waves+)
           ((isolation-branch-waves) +m-iso-branches+)
           ((cold-novelty-bypasses)  +m-cold-bypasses+)
           (else -1))))
    (when (fx>= idx 0)
      (%metric-add! coord idx delta)))
  (void))

(def (spec-draft-reset-metrics! (coord : speculative-draft-coordinator)) => :void
  (let ((mv (speculative-draft-coordinator-metrics coord)))
    (let lp ((i 0))
      (when (fx< i +metric-count+)
        (atomic-fxbox-set! (vector-ref mv i) 0 (memory-order release))
        (lp (fx+ i 1)))))
  (void))

(def (spec-draft-telemetry (coord : speculative-draft-coordinator))
  (let ((endog (spec-draft-active-endogenous-provider coord)))
    (hash ("hot_path_wired"        #t)
          ("symbolic_dfa_hits"     (%metric-ref coord +m-sym-dfa-hits+))
          ("symbolic_dfa_tokens"   (%metric-ref coord +m-sym-dfa-toks+))
          ("lineage_hits"          (%metric-ref coord +m-lineage-hits+))
          ("endogenous_hits"       (%metric-ref coord +m-endogenous-hits+))
          ("mtp_hits"              (%metric-ref coord +m-mtp-hits+))
          ("root_only_fallbacks"   (%metric-ref coord +m-root-fallbacks+))
          ("total_drafted_nodes"   (%metric-ref coord +m-drafted-nodes+))
          ("lookahead_hook_fires"  (%metric-ref coord +m-lookahead-fires+))
          ("lineage_scratch_waves" (%metric-ref coord +m-scratch-waves+))
          ("m8_branch_waves"       (%metric-ref coord +m-iso-branches+))
          ("hot_suffix_salvages"   (%metric-ref coord +m-hot-salvages+))
          ("closed_set_l2_hits"    (%metric-ref coord +m-closed-l2-hits+))
          ("cold_novelty_bypasses" (%metric-ref coord +m-cold-bypasses+))
          ("provider_gen"          (spec-draft-provider-gen coord))
          ("closed"                (spec-draft-coordinator-closed? coord))
          ("endogenous_registered" (if endog (symbol->string (draft-provider-id (:- endog draft-provider))) #f)))))

;; =========================================================================
;; 4. Tracked CLOS-MOP Prototype & Serving-Regime Specialization
;; =========================================================================

(.def (SpeculativeDraftCoordinator. self [AlgorithmEngineBase.])
  feature-name:        'speculative-draft
  implementation-name: 'decode-borrow-fenced-speculative-draft-coordinator
  zero-ulp-exact?:     #t
  create-coordinator:  create-speculative-draft-coordinator
  create-lease-slot:   create-spec-lease-slot
  compatible?:         spec-draft-compatible?
  adaptive-branch-k:   spec-draft-adaptive-topk-branch-k
  adaptive-window:     spec-draft-adaptive-window-step
  vsync-width-cap:     spec-draft-vsync-width-cap)

(defmethod/tracked (engine-contract-admissible? (eng (prototype SpeculativeDraftCoordinator.)) ctx)
  (qualifier contract-and)
  (let ((open?  (and (list? ctx) (assq 'coordinator-open? ctx)))
        (cap    (and (list? ctx) (assq 'max-window ctx)))
        (cd-max (and (list? ctx) (assq 'cooldown-max ctx))))
    (and (or (not open?) (eq? (cdr open?) #t))
         (or (not cap) (and (fixnum? (cdr cap)) (fx>= (cdr cap) 0)))
         (or (not cd-max) (and (fixnum? (cdr cd-max)) (fx>= (cdr cd-max) 1))))))

(defmethod/tracked (engine-capabilities (eng (prototype SpeculativeDraftCoordinator.)))
  (qualifier policy-append)
  '(borrow-fenced-resource-drain
    generation-fenced-provider-registry
    finite-guarded-adaptive-window
    unwind-safe-closed-set-l2-ranker
    lock-free-lineage-scratch-pool
    zero-ulp-hot-suffix-salvage))

(defmethod/tracked (engine-specialize (eng (prototype SpeculativeDraftCoordinator.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . linear-fastpath-cold-novelty-bypass)
    (max-branch-k . 1)
    (max-draft-width . 4)
    (enable-closed-set-ranker . #f)
    (min-confidence-prob . 0.55)))

(defmethod/tracked (engine-specialize (eng (prototype SpeculativeDraftCoordinator.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  '((strategy . multi-branch-tree-with-l2-ranker-and-salvage)
    (max-branch-k . 4)
    (max-draft-width . 16)
    (enable-closed-set-ranker . #t)
    (min-confidence-prob . 0.30)))
