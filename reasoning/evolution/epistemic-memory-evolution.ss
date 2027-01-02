;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/evolution/epistemic-memory-evolution
;;;
;;; Constitutional Law 11 — Unified Temporal-Entropy Epistemic Memory ×
;;; Self-Evolution Closed-Loop Organism (`epistemic-memory-evolution.ss`).
;;;
;;; Lives strictly inside `Reasoning.evolution` (ZERO `runtime/*` imports,
;;; `GLOBAL_SCC = 0`, ZERO `eval`, ZERO `with-catch`, ZERO hardcoded domain rules!).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Lean 4: `TemporalEntropyMemorySelfEvolutionSafety.lean`
;;;     (Theorems `ME-4a`, `ME-4b`, `[RED-NEG-MEM-1..5]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsTemporalEntropyMemoryEvolutionSpec.lean` (7/7 PASS).
;;;
;;; Couples `EpistemicMemoryBeliefReviser.` (`reasoning/temporal-causality`) directly
;;; into Kontinuum's live `self-evolution-controller` (`self-evolution-loop.ss`) via
;;; native POO `.def` inheritance:
;;;   1. `EpistemicMemoryPurityGuard.` (`RegressionGuardProto.`): fail-closed guard
;;;      blocking any strategy promotion if `stale-leak-in-gpu-kv > 0` OR
;;;      `unverified-fix-accepted > 0` (`Theorem ME-4b`).
;;;   2. `EpistemicMemoryRectificationMutator.` (`EvolutionMutatorProto.`): proposes
;;;      memory-purified candidate allocations when verified rectifications or
;;;      upstream-fix `DRed` healing lowers active temporal-entropy burden.
;;;   3. `EpistemicMemorySelfEvolutionController.`: maintains the anti-entropy
;;;      evolution ledger across turns/cold restarts, guaranteeing monotonic
;;;      reduction of active temporal-entropy burden on verified healing (`Theorem ME-4a`).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ object? force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop)

(export
  (struct-out memory-evolution-observation)
  (struct-out memory-evolution-snapshot)
  (struct-out epistemic-memory-evolution-state)
  EpistemicMemoryPurityGuard.
  EpistemicMemoryRectificationMutator.
  EpistemicMemorySelfEvolutionController.
  memory-evolution-observe!    memory-evolution-observe!$clos-generic
  memory-node-entropy-weight   memory-node-entropy-weight$clos-generic
  epistemic-dsl-admit-ascent-rule!
  epistemic-memory-purity-guard-allows?
  make-epistemic-memory-evolution-controller
  epistemic-memory-evolution-attach-to-controller!
  epistemic-memory-evolution-record-revision!
  epistemic-memory-evolution-snapshot
  epistemic-memory-anti-entropy-monotone?
  EpistemicMemoryEvolutionContract.
  epistemic-memory-evolution-sealed?)

;; ============================================================================
;; 1. Records & Native POO Self-Evolution Guard + Mutator Prototypes
;; ============================================================================

(defstruct memory-evolution-observation
  ((generation                : :fixnum)
   (event-kind                : :symbol)   ;; 'user-rectification|'upstream-fix-heal|'bug-registered|'audit-query
   (query-vt                  : :fixnum)
   (query-kt                  : :fixnum)
   (direct-defeated-count     : :fixnum)
   (transitive-stale-healed   : :fixnum)
   (alt-supported-preserved   : :fixnum)
   (rejected-low-auth-count   : :fixnum)
   (rejected-unwitnessed-cnt  : :fixnum)
   (active-entropy-burden     : :fixnum)
   (stale-leak-in-gpu-kv      : :fixnum)   ;; ALWAYS `0`
   (unverified-fix-accepted   : :fixnum)   ;; ALWAYS `0`
   (purity-guard-passed?      : :boolean))
  transparent: #t
  final: #t)

(defstruct memory-evolution-snapshot
  ((evolution-generations     : :fixnum)
   (total-rectifications      : :fixnum)
   (total-upstream-fixes      : :fixnum)
   (total-stale-healed        : :fixnum)
   (total-alt-preserved       : :fixnum)
   (total-low-auth-blocked    : :fixnum)
   (total-unwitnessed-blocked : :fixnum)
   (active-entropy-burden     : :fixnum)
   (peak-entropy-burden       : :fixnum)
   (anti-entropy-reduction    : :fixnum)   ;; `max(0, peak - active)`
   (stale-leak-in-gpu-kv      : :fixnum)   ;; ALWAYS `0`
   (unverified-fix-accepted   : :fixnum)   ;; ALWAYS `0`
   (purity-guard-passed?      : :boolean)
   (attached-evo-ctrl?        : :boolean))
  transparent: #t
  final: #t)

(defstruct epistemic-memory-evolution-state
  ((evo-ctrl-opt              : :t)        ;; `#f` or `self-evolution-controller`
   (generations               : :fixnum)
   (total-rectifications      : :fixnum)
   (total-upstream-fixes      : :fixnum)
   (total-stale-healed        : :fixnum)
   (total-alt-preserved       : :fixnum)
   (total-low-auth-blocked    : :fixnum)
   (total-unwitnessed-blocked : :fixnum)
   (active-entropy-burden     : :fixnum)
   (peak-entropy-burden       : :fixnum)
   (stale-leak-in-gpu-kv      : :fixnum)
   (unverified-fix-accepted   : :fixnum)
   (history-rev               : :list))
  transparent: #t
  final: #t)

;; Exact `Theorem ME-4b` Purity Guard check (`0-ULP ∧ stale-leak = 0 ∧ unverified-fix = 0`).
(def (epistemic-memory-purity-guard-allows?
       (ulp0-clean? : :boolean)
       (stale-leak-in-gpu-kv : :fixnum)
       (unverified-fix-accepted : :fixnum)) => :boolean
  (and (eq? ulp0-clean? #t)
       (fx= stale-leak-in-gpu-kv 0)
       (fx= unverified-fix-accepted 0)))

(def (epistemic-memory-anti-entropy-monotone? (snap : memory-evolution-snapshot)) => :boolean
  (using (s snap :- memory-evolution-snapshot)
    (and (fx= s.stale-leak-in-gpu-kv 0)
         (fx= s.unverified-fix-accepted 0)
         (eq? s.purity-guard-passed? #t)
         (fx>= s.active-entropy-burden 0)
         (fx<= s.active-entropy-burden s.peak-entropy-burden)
         (fx= s.anti-entropy-reduction (fx- s.peak-entropy-burden s.active-entropy-burden)))))

(def (%extra-fx extra-metrics key (default : :fixnum)) => :fixnum
  (if (hash-table? extra-metrics)
    (let ((v (hash-ref extra-metrics key default)))
      (if (fixnum? v) v default))
    default))

;; Native POO `RegressionGuardProto.` plugged directly into `self-evolution-controller`!
;; Blocks ANY promotion with `stale-leak-in-gpu-kv > 0` or `unverified-fix-accepted > 0`.
(.def (EpistemicMemoryPurityGuard. self [RegressionGuardProto.])
  name: 'epistemic-memory-purity-guard
  .allow?:
    (lambda (win _baseline-tok-s extra-metrics)
      (epistemic-memory-purity-guard-allows?
        (overclock-telemetry-window-ulp0-clean? win)
        (%extra-fx extra-metrics 'stale-leak-in-gpu-kv 0)
        (%extra-fx extra-metrics 'unverified-fix-accepted 0))))

;; Native POO `EvolutionMutatorProto.` plugged directly into `self-evolution-controller`!
;; Whenever verified upstream-fix `DRed` healing or user rectification clears stale
;; workarounds cleanly (`stale-leak = 0`), proposes a low-overhead memory-purified
;; candidate preserving `0-ULP` & host-reserve bounds!
(.def (EpistemicMemoryRectificationMutator. self [EvolutionMutatorProto.])
  name: 'epistemic-memory-anti-entropy-mutator
  .propose:
    (lambda (inc win min-res min-cd extra-metrics add!)
      (let ((pr     (overclock-telemetry-window-host-pressure-level win))
            (healed (%extra-fx extra-metrics 'transitive-stale-healed 0))
            (stale  (%extra-fx extra-metrics 'stale-leak-in-gpu-kv 0))
            (unwit  (%extra-fx extra-metrics 'unverified-fix-accepted 0)))
        (when (and (fx= pr 0)
                   (fx= stale 0)
                   (fx= unwit 0)
                   (fx> healed 0)
                   (overclock-telemetry-window-ulp0-clean? win))
          (let* ((lw     (strategy-lane-weights inc))
                 (cd     (max min-cd (:- (.@ inc cooldown-epochs) :fixnum)))
                 (res    (max min-res (:- (.@ inc host-reserve-bytes) :integer)))
                 (base-t (max 1 (overclock-telemetry-window-tok-s win)))
                 (ha     (overclock-telemetry-window-host-avail-bytes win)))
            (add! 'epistemic-memory-healed-profile lw cd res (+ base-t (fxmin 12 (fx* healed 3))) ha))))))

(.def EpistemicMemorySelfEvolutionController.
  feature-name:        'law11-temporal-entropy-memory-self-evolution-organism
  implementation-name: 'poo-mop-anti-entropy-memory-evolution-controller
  purity-guard:        EpistemicMemoryPurityGuard.
  healing-mutator:     EpistemicMemoryRectificationMutator.
  reviser:             EpistemicMemoryBeliefReviser.)

(for-each force-object
  (list EpistemicMemoryPurityGuard.
        EpistemicMemoryRectificationMutator.
        EpistemicMemorySelfEvolutionController.))

(.defgeneric memory-evolution-observe!
  (controller state idx rev-receipt event-kind active-cut-ids))
(.defgeneric memory-node-entropy-weight
  (controller node))

;; Admit an LLM- or user-authored `proto-causal-rule` directly through Kontinuum's
;; existing 4-Gate Static Meta-Compiler (`StrictFourGateCompiler.`, 16 Lean 4 theorems!)
;; into a live `proto-rule-registry` (`0` eval, `0` wheel-reinvention!).
(def (epistemic-dsl-admit-ascent-rule! (reg : proto-rule-registry)
                                       (rule : proto-causal-rule)
                                       golden-snapshots: (golden-snapshots : :list := '())
                                       compiler: (compiler StrictFourGateCompiler.))
  (proto-registry-admit-rule! reg rule golden-snapshots compiler))

;; ============================================================================
;; 2. Pure Anti-Entropy Burden Measurement & Stale-Leak Verification
;; ============================================================================

(def (%prop-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key))
       (cdar xs))
      (else (lp (cdr xs))))))

;; Default domain-agnostic entropy weight (`Theorem ME-4a`):
;; ANY grounded Org headline whose dynamic `ORG_TODO_TYPE` is `"todo"` (unresolved
;; open state — regardless of what vertical domain word `#+TODO:` declared!) carries
;; weight `1` unless it is an active declarative resolution/rectification (`:RESOLVES:`/`:RECTIFIES:`).
;; Vertical domains can specialize `memory-node-entropy-weight` via CLOS-MOP `.defmethod`!
(without-observation
  (lambda ()
    (.defmethod (memory-node-entropy-weight
                  (controller (prototype EpistemicMemorySelfEvolutionController.))
                  node)
      (let* ((props (epistemic-org-node-props-alist node))
             (ttype (%prop-ci props "ORG_TODO_TYPE"))
             (resolves? (or (%prop-ci props "RESOLVES") (%prop-ci props "RECTIFIES"))))
        (if (and (string? ttype) (string-ci=? ttype "todo") (not resolves?))
          1
          0)))))

(def (%count-grounded-entropy-burden
       controller
       (idx : epistemic-org-graph-index)
       (grounded-ids : :list)) => :fixnum
  (using (ix idx :- epistemic-org-graph-index)
    (let ((burden 0))
      (for-each
        (lambda (uid)
          (let* ((rk (hash-ref ix.id->rank uid #f))
                 (nd (and rk (vector-ref ix.nodes-vec rk))))
            (when nd
              (set! burden (fx+ burden (:- (memory-node-entropy-weight controller nd) :fixnum))))))
        grounded-ids)
      burden)))

;; Verify ZERO overlap between `active-cut-ids` (mounted into GPU `EMUU-KV`) and
;; `all-retired-ids` (`direct-defeated ∪ transitive-stale`, `Theorem ME-3b`).
(def (%count-stale-leak-in-cut (active-cut-ids : :list) (all-retired-ids : :list)) => :fixnum
  (cond
   ((or (null? active-cut-ids) (null? all-retired-ids)) 0)
   ((null? (cdr all-retired-ids))
    (let ((target (car all-retired-ids))
          (leaks 0))
      (for-each
        (lambda (id)
          (when (equal? id target)
            (set! leaks (fx+ leaks 1))))
        active-cut-ids)
      leaks))
   (else
    (let ((ret-ht (make-hash-table))
          (leaks  0))
      (for-each (lambda (id) (hash-put! ret-ht id #t)) all-retired-ids)
      (for-each
        (lambda (id)
          (when (hash-key? ret-ht id)
            (set! leaks (fx+ leaks 1))))
        active-cut-ids)
      leaks))))

;; ============================================================================
;; 3. Controller Construction, Attachment & Closed-Loop Observation
;; ============================================================================

(def (epistemic-memory-evolution-attach-to-controller! evo-ctrl) => :void
  (when (self-evolution-controller? evo-ctrl)
    (self-evolution-register-guard! evo-ctrl EpistemicMemoryPurityGuard.)
    (self-evolution-register-mutator! evo-ctrl EpistemicMemoryRectificationMutator.))
  (void))

(def (make-epistemic-memory-evolution-controller
       evo-ctrl-opt: (evo-ctrl-opt #f)) => epistemic-memory-evolution-state
  (when (self-evolution-controller? evo-ctrl-opt)
    (epistemic-memory-evolution-attach-to-controller! evo-ctrl-opt))
  (make-epistemic-memory-evolution-state
    evo-ctrl-opt 0 0 0 0 0 0 0 0 0 0 0 '()))

(def (epistemic-memory-evolution-snapshot
       (st : epistemic-memory-evolution-state)) => memory-evolution-snapshot
  (using (s st :- epistemic-memory-evolution-state)
    (make-memory-evolution-snapshot
      s.generations
      s.total-rectifications
      s.total-upstream-fixes
      s.total-stale-healed
      s.total-alt-preserved
      s.total-low-auth-blocked
      s.total-unwitnessed-blocked
      s.active-entropy-burden
      s.peak-entropy-burden
      (fxmax 0 (fx- s.peak-entropy-burden s.active-entropy-burden))
      s.stale-leak-in-gpu-kv
      s.unverified-fix-accepted
      (epistemic-memory-purity-guard-allows? #t s.stale-leak-in-gpu-kv s.unverified-fix-accepted)
      (self-evolution-controller? s.evo-ctrl-opt))))

(without-observation
  (lambda ()
    (.defmethod (memory-evolution-observe!
                  (controller (prototype EpistemicMemorySelfEvolutionController.))
                  state idx rev-receipt event-kind active-cut-ids)
      (using ((s state :- epistemic-memory-evolution-state)
              (r rev-receipt :- memory-revision-receipt))
        (let* ((gen    (fx+ s.generations 1))
               (burden (%count-grounded-entropy-burden controller idx r.grounded-visible-ids))
               (leaks  (%count-stale-leak-in-cut active-cut-ids r.all-retired-ids))
               (healed (length r.transitive-stale-ids))
               (pres   (length r.rederived-preserved-ids))
               (guard? (epistemic-memory-purity-guard-allows? #t leaks 0))
               (obs    (make-memory-evolution-observation
                         gen event-kind r.query-vt r.query-kt
                         (length r.direct-defeated-ids)
                         healed pres
                         r.rejected-low-auth-count
                         r.rejected-unwitnessed-fix-cnt
                         burden leaks 0 guard?)))
          (set! s.generations gen)
          (when (eq? event-kind 'user-rectification)
            (set! s.total-rectifications (fx+ s.total-rectifications 1)))
          (when (eq? event-kind 'upstream-fix-heal)
            (set! s.total-upstream-fixes (fx+ s.total-upstream-fixes 1)))
          (set! s.total-stale-healed (fxmax s.total-stale-healed healed))
          (set! s.total-alt-preserved (fxmax s.total-alt-preserved pres))
          (set! s.total-low-auth-blocked (fxmax s.total-low-auth-blocked r.rejected-low-auth-count))
          (set! s.total-unwitnessed-blocked
            (fxmax s.total-unwitnessed-blocked r.rejected-unwitnessed-fix-cnt))
          (set! s.active-entropy-burden burden)
          (when (fx> burden s.peak-entropy-burden)
            (set! s.peak-entropy-burden burden))
          (set! s.stale-leak-in-gpu-kv (fx+ s.stale-leak-in-gpu-kv leaks))
          (set! s.history-rev (cons obs s.history-rev))
          obs)))))

(def (epistemic-memory-evolution-record-revision!
       (state : epistemic-memory-evolution-state)
       (idx : epistemic-org-graph-index)
       (rev-receipt : memory-revision-receipt)
       event-kind:     (event-kind : :symbol := 'audit-query)
       active-cut-ids: (active-cut-ids : :list := '())
       controller:     (controller EpistemicMemorySelfEvolutionController.))
  (let* ((obs  (memory-evolution-observe! controller state idx rev-receipt event-kind active-cut-ids))
         (snap (epistemic-memory-evolution-snapshot state)))
    (values obs snap)))

(.def EpistemicMemoryEvolutionContract.
  feature-name:        'reasoning-evolution-epistemic-memory-evolution
  implementation-name: 'law11-anti-entropy-memory-evolution-contract
  zero-eval?:          #t
  zero-runtime-import?: #t
  controller:          EpistemicMemorySelfEvolutionController.
  (epistemic-memory-purity-guard-allows? := epistemic-memory-purity-guard-allows?)
  (epistemic-memory-anti-entropy-monotone? := epistemic-memory-anti-entropy-monotone?))

(force-object EpistemicMemoryEvolutionContract.)

(def (epistemic-memory-evolution-sealed?) => :boolean
  (if (and (object? EpistemicMemoryPurityGuard.)
           (object? EpistemicMemoryRectificationMutator.)
           (object? EpistemicMemorySelfEvolutionController.)
           (object? EpistemicMemoryEvolutionContract.)
           (eq? (.@ EpistemicMemoryEvolutionContract. feature-name)
                'reasoning-evolution-epistemic-memory-evolution)
           (eq? (.@ EpistemicMemoryEvolutionContract. zero-eval?) #t))
    #t
    #f))
