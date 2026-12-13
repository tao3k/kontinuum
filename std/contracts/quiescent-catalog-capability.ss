;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 POO CLOS-MOP Quiescent Operator-Catalog Hot-Swap Capability
;;; (`std/contracts/quiescent-catalog-capability.ss`).
;;;
;;; Built natively on `:tao3k/kontinuum/std/contracts/capability-mop`
;;; (open POO prototype `QuiescentCatalogCap.` inheriting `CapabilitySliceBase.`,
;;; checked `:clan/poo/type` `Record` `ProcedureType` contract via CLOS
;;; `contract-and`, wait-free atomic persistent-map registry, and open CLOS
;;; `capability-invoke` / `capability-predicate?` generics; Lean 4 Theorems 59, 60 & 65).
;;;
;;; Strictly ZERO upward imports, ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .def .o .cc .mix)
        (only-in :clan/poo/type
                 define-type Record Object Symbol Bool Or Exactly)
        "types.ss"
        "capability-mop.ss")

(export
  QuiescentSwapOutcomeSymbol
  QuiescentSwapReceiptBaseContract
  QuiescentCatalogCoordinatorHandleType
  QuiescentCatalogContract
  QuiescentCatalogCap.
  make-quiescent-catalog-capability
  quiescent-catalog-capability?
  register-quiescent-catalog-capability!
  unregister-quiescent-catalog-capability!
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

;; ── 1. Canonical SSOT Value Contracts & MOP Slice Prototype ────────────────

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

(define-type QuiescentCatalogContract
  (.mix (Record coordinator?:     [ProcedureType]
                make-coordinator: [ProcedureType]
                active-snapshot:  [ProcedureType]
                active-machine:   [ProcedureType]
                open-turn!:       [ProcedureType]
                stage-tool!:      [ProcedureType]
                close-think!:     [ProcedureType]
                close-turn!:      [ProcedureType]
                stage-or-commit!: [ProcedureType]
                telemetry:        [ProcedureType])
        CapabilitySliceContract))

(.def (QuiescentCatalogCap. self [CapabilitySliceBase.])
  feature-name: 'quiescent-catalog-hot-swap-capability
  slice-name:   'quiescent.catalog
  .contract:    QuiescentCatalogContract)

(def (make-quiescent-catalog-capability
       (id : :symbol)
       %coordinator? %make-coordinator %active-snapshot %active-machine
       %open-turn! %stage-tool! %close-think! %close-turn! %stage-or-commit! %telemetry)
  (.mix (.o provider-id:      id
            registered?:      #t
            coordinator?:     %coordinator?
            make-coordinator: %make-coordinator
            active-snapshot:  %active-snapshot
            active-machine:   %active-machine
            open-turn!:       %open-turn!
            stage-tool!:      %stage-tool!
            close-think!:     %close-think!
            close-turn!:      %close-turn!
            stage-or-commit!: %stage-or-commit!
            telemetry:        %telemetry)
        QuiescentCatalogCap.))

(def (quiescent-catalog-capability? x) => :boolean
  (capability-slice-instance? x QuiescentCatalogCap.))

;; ── 2. Wait-Free Registry & CLOS-MOP Blind Operations ──────────────────────

(def (register-quiescent-catalog-capability! cap)
  (register-capability-slice! 'quiescent.catalog cap))
(def (unregister-quiescent-catalog-capability!)
  (unregister-capability-slice! 'quiescent.catalog))
(def (active-quiescent-catalog-capability)
  (active-capability-slice 'quiescent.catalog))
(def (with-quiescent-catalog-capability cap thunk)
  (with-capability-slice 'quiescent.catalog cap thunk))

(def (quiescent-cap-coordinator? x) => :boolean
  (predicate-capability-slice? 'quiescent.catalog 'coordinator? x))

(def QuiescentCatalogCoordinatorHandleType
  (make-capability-handle-type
    'kontinuum.std.contracts.quiescent-catalog-coordinator-handle
    'quiescent.catalog
    'coordinator?))

(def (quiescent-cap-make-coordinator
       initial-machine:       (init-mach #f)
       publish-process-wide?: (pub? #f))
  (invoke-capability-slice 'quiescent.catalog 'make-coordinator init-mach pub?))

(def (quiescent-cap-active-snapshot coord)
  (invoke-capability-slice 'quiescent.catalog 'active-snapshot coord))

(def (quiescent-cap-active-machine coord)
  (invoke-capability-slice 'quiescent.catalog 'active-machine coord))

(def (quiescent-cap-open-turn! coord)
  (invoke-capability-slice 'quiescent.catalog 'open-turn! coord))

(def (quiescent-cap-stage-tool! coord (tool-bit : :fixnum)) => :boolean
  (and (invoke-capability-slice 'quiescent.catalog 'stage-tool! coord tool-bit) #t))

(def (quiescent-cap-close-think! coord) => :boolean
  (and (invoke-capability-slice 'quiescent.catalog 'close-think! coord) #t))

(def (quiescent-cap-close-turn! coord)
  (invoke-capability-slice 'quiescent.catalog 'close-turn! coord))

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
  (invoke-capability-slice 'quiescent.catalog 'stage-or-commit!
                           coord mach dig promoted-n ver-ok? gain-ok? jitter-pct
                           exp-gen-opt weights-id kv-toks))

(def (quiescent-cap-telemetry coord)
  (invoke-capability-slice 'quiescent.catalog 'telemetry coord))
