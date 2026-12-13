;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Blind Quiescent Operator-Catalog Hot-Swap Capability Registry
;;; (`std/contracts/quiescent-catalog-capability.ss`).
;;;
;;; Inverts every `kernel/tile-crucible -> runtime/evolution` dependency edge
;;; through a pure Tier-1 capability contract (Lean 4 Theorems 59 & 60):
;;;   - `runtime/evolution/quiescent-catalog-swap.ss` registers the live
;;;     quiescent coordinator backend at module load (downward `runtime -> std`).
;;;   - `kernel/tile-crucible/{types,platform-bridge,catalog-persistence}.ss`
;;;     depend ONLY on this Tier-1 contract (downward `kernel -> std`).
;;;   - Unregistered dispatch fails closed with an explicit typed error;
;;;     predicate `quiescent-cap-coordinator?` returns `#f` when unregistered.
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/spinlock
        (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type
                 define-type Type. Record Object Symbol String Bool Or Exactly)
        :tao3k/kontinuum/std/contracts/types)

(export
  QuiescentSwapOutcomeSymbol
  QuiescentSwapReceiptBaseContract
  QuiescentCatalogCoordinatorHandleType
  (struct-out quiescent-catalog-capability)
  register-quiescent-catalog-capability!
  unregister-quiescent-catalog-capability!
  current-quiescent-catalog-capability
  active-quiescent-catalog-capability
  with-quiescent-catalog-capability
  quiescent-cap-coordinator?
  quiescent-cap-make-coordinator
  quiescent-cap-active-snapshot
  quiescent-cap-active-machine
  quiescent-cap-open-turn!
  quiescent-cap-stage-tool!
  quiescent-cap-close-think!
  quiescent-cap-close-turn!
  quiescent-cap-stage-or-commit!
  quiescent-cap-telemetry)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Canonical Single Source of Truth Contracts (ZERO `Any`) ────────────────

(define-type QuiescentSwapOutcomeSymbol
  (Or (Exactly 'committed-quiescent)
      (Exactly 'staged-for-quiescent-boundary)
      (Exactly 'committed-at-turn-boundary)
      (Exactly 'rolled-back-monotonic)
      (Exactly 'quiescent-busy-cannot-rollback)
      (Exactly 'stale-base-gen-conflict)
      (Exactly 'rejected-unsafe)
      (Exactly 'evolution-declined)
      (Exactly 'rollback-history-empty)))

(define-type QuiescentSwapReceiptBaseContract
  (.cc (Record admitted?:         [Bool]
               outcome:           [QuiescentSwapOutcomeSymbol]
               selected-route:    [Symbol]
               epoch-id:          [PositiveInt]
               fence-gen:         [PositiveInt]
               evo-epoch:         [PositiveInt]
               kv-reusable?:      [Bool]
               weight-reloads:    [NonNegativeInt]
               torn-reads:        [NonNegativeInt]
               pending?:          [Bool]
               snapshot:          [Object])
       identity: 'kontinuum.std.contracts.quiescent-swap-receipt-base))

;; ── Blind Capability Record & Spinlock Registry ────────────────────────────

(defstruct quiescent-catalog-capability
  ((id                  : :symbol)
   (coordinator?-fn     : :t)
   (make-coordinator-fn : :t)
   (active-snapshot-fn  : :t)
   (active-machine-fn   : :t)
   (open-turn!-fn       : :t)
   (stage-tool!-fn      : :t)
   (close-think!-fn     : :t)
   (close-turn!-fn      : :t)
   (stage-or-commit!-fn : :t)
   (telemetry-fn        : :t))
  transparent: #t
  final: #t)

(def *quiescent-cap-registry-lock* (SpinLock))
(def *registered-quiescent-cap* #f)

(def current-quiescent-catalog-capability (make-parameter #f))

(def (register-quiescent-catalog-capability! (cap : quiescent-catalog-capability))
  (with-spin-lock *quiescent-cap-registry-lock*
    (lambda () (set! *registered-quiescent-cap* cap)))
  cap)

(def (unregister-quiescent-catalog-capability!)
  (with-spin-lock *quiescent-cap-registry-lock*
    (lambda () (set! *registered-quiescent-cap* #f)))
  (void))

(def (active-quiescent-catalog-capability)
  (or (current-quiescent-catalog-capability)
      (with-spin-lock *quiescent-cap-registry-lock*
        (lambda () *registered-quiescent-cap*))))

(def (with-quiescent-catalog-capability (cap : quiescent-catalog-capability) thunk)
  (parameterize ((current-quiescent-catalog-capability cap))
    (thunk)))

(def (%require-quiescent-cap (op : :symbol)) => quiescent-catalog-capability
  (let ((cap (active-quiescent-catalog-capability)))
    (unless (quiescent-catalog-capability? cap)
      (error "quiescent-catalog-capability: no registered backend" op))
    cap))

;; ── Fail-Closed Predicate & Blind Operations (Lean 4 Theorem 59) ───────────

(def (quiescent-cap-coordinator? x) => :boolean
  (let ((cap (active-quiescent-catalog-capability)))
    (and (quiescent-catalog-capability? cap)
         (procedure? (quiescent-catalog-capability-coordinator?-fn cap))
         (and ((quiescent-catalog-capability-coordinator?-fn cap) x) #t))))

(define-type (QuiescentCatalogCoordinatorHandleType @ Type.)
  identity: 'kontinuum.std.contracts.quiescent-catalog-coordinator-handle
  .element?: quiescent-cap-coordinator?)

(def (quiescent-cap-make-coordinator
       initial-machine:       (init-mach #f)
       publish-process-wide?: (pub? #f))
  (let ((cap (%require-quiescent-cap 'make-coordinator)))
    ((quiescent-catalog-capability-make-coordinator-fn cap) init-mach pub?)))

(def (quiescent-cap-active-snapshot coord)
  (let ((cap (%require-quiescent-cap 'active-snapshot)))
    ((quiescent-catalog-capability-active-snapshot-fn cap) coord)))

(def (quiescent-cap-active-machine coord)
  (let ((cap (%require-quiescent-cap 'active-machine)))
    ((quiescent-catalog-capability-active-machine-fn cap) coord)))

(def (quiescent-cap-open-turn! coord)
  (let ((cap (%require-quiescent-cap 'open-turn!)))
    ((quiescent-catalog-capability-open-turn!-fn cap) coord)))

(def (quiescent-cap-stage-tool! coord (tool-bit : :fixnum)) => :boolean
  (let ((cap (%require-quiescent-cap 'stage-tool!)))
    (and ((quiescent-catalog-capability-stage-tool!-fn cap) coord tool-bit) #t)))

(def (quiescent-cap-close-think! coord) => :boolean
  (let ((cap (%require-quiescent-cap 'close-think!)))
    (and ((quiescent-catalog-capability-close-think!-fn cap) coord) #t)))

(def (quiescent-cap-close-turn! coord)
  (let ((cap (%require-quiescent-cap 'close-turn!)))
    ((quiescent-catalog-capability-close-turn!-fn cap) coord)))

(def (quiescent-cap-stage-or-commit!
       coord mach
       artifact-digest:     (dig "")
       promoted-op-count:   (promoted-n 0)
       verified?:           (ver-ok? #f)
       pareto-gain?:        (gain-ok? #f)
       host-jitter-pct:     (jitter-pct 0)
       expected-base-gen:   (exp-gen-opt #f)
       producer-weights-id: (weights-id 1)
       kv-token-count:      (kv-toks 4096))
  (let ((cap (%require-quiescent-cap 'stage-or-commit!)))
    ((quiescent-catalog-capability-stage-or-commit!-fn cap)
     coord mach dig promoted-n ver-ok? gain-ok? jitter-pct exp-gen-opt weights-id kv-toks)))

(def (quiescent-cap-telemetry coord)
  (let ((cap (%require-quiescent-cap 'telemetry)))
    ((quiescent-catalog-capability-telemetry-fn cap) coord)))
