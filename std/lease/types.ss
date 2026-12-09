;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level `Std.Lease` Interfaces, Sealed Value Records, Algebraic POO
;;; Contracts & Scope Type (`std/lease/types.ss`, ZERO unsafe `Any`).
;;;
;;; Provides conserved multi-dimensional resource-quota ledgers, CAS-guarded
;;; tri-state leases (`'active | 'hibernated | 'released`), epoch-fenced
;;; fail-closed admission policies (`contract-and`), and 128B `still`-slab
;;; telemetry shared across `Runtime` and `Server` planes.
;;;
;;; Strictly ZERO C/FFI imports.

(import :std/interface
        (only-in :clan/poo/object .cc .mix)
        (only-in :clan/poo/type
                 define-type Type Type. Function. Record
                 Object Symbol String Bool Unit List Pair Or OrFalse Exactly)
        (only-in :clan/poo/number Integer)
        "../contracts/types.ss"
        "../telemetry/types.ss")

(export
  ;; Native `:std/interface` O(1) vtable contracts
  LeaseLedgerIface
  LeaseLedgerIface?
  is-LeaseLedgerIface?
  LeaseLedgerIface-acquire!
  LeaseLedgerIface-release!
  LeaseLedgerIface-hibernate!
  LeaseLedgerIface-rehydrate!
  LeaseLedgerIface-conserved?
  LeaseLedgerIface-total-vector
  LeaseLedgerIface-free-vector
  LeaseLedgerIface-leased-vector
  LeaseLedgerIface-active-count
  LeaseLedgerIface-policy-epoch
  LeaseLedgerIface-bump-epoch!
  LeaseLedgerIface-close!

  LeasePolicyIface
  LeasePolicyIface?
  is-LeasePolicyIface?
  LeasePolicyIface-policy-name
  LeasePolicyIface-admit?

  ;; Sealed value records
  (struct-out lease-handle)
  (struct-out lease-decision)

  ;; Canonical algebraic POO types (ZERO `Any`)
  LeaseStateSymbol
  PressureLevelSymbol
  S64VectorType
  ResourceVectorType
  LeaseHolderIdType
  LeaseHandleType
  LeaseDecisionType
  LeaseLedgerType
  LeasePolicyIfaceType
  LeaseReleaseFnType
  LeaseStatEntryType
  LeasePolicyRecord
  LeaseDomainRecord
  StdLeaseScopeType)

;; ============================================================================
;; 1. Native Gerbil `:std/interface` Contracts (O(1) Unboxed Vtable Dispatch)
;; ============================================================================

(interface LeaseLedgerIface
  (acquire! holder-id req-vec epoch policy-ctx)
  (release! handle) => :boolean
  (hibernate! handle reclaim-vec) => :boolean
  (rehydrate! handle) => :boolean
  (conserved?) => :boolean
  (total-vector)
  (free-vector)
  (leased-vector)
  (active-count) => :fixnum
  (policy-epoch) => :fixnum
  (bump-epoch!) => :fixnum
  (close!) => :fixnum)

(interface LeasePolicyIface
  (policy-name) => :symbol
  (admit? free-vec req-vec ctx) => :boolean)

;; ============================================================================
;; 2. Sealed Value Records (`final: #t`, Zero Runtime Field Reflection)
;; ============================================================================

;; CAS-guarded tri-state resource lease handle (`state-box`: 0=active, 1=hibernated, 2=released).
(defstruct lease-handle
  ((id          :- :fixnum)
   (holder-id   :- :t)
   (scope-id    :- :symbol)
   (epoch       :- :fixnum)
   state-box
   granted-vec
   held-vec
   reclaim-vec)
  final: #t
  transparent: #t)

;; Structured fail-closed lease acquisition verdict with diagnostics.
(defstruct lease-decision
  ((admitted?     :- :boolean)
   (reason        :- :symbol)
   handle
   remaining-vec
   (diagnostics   :- :list))
  final: #t
  transparent: #t)

;; ============================================================================
;; 3. Algebraic POO Types & Sealed Scope Contract (ZERO `Any`)
;; ============================================================================

(define-type LeaseStateSymbol
  (Or (Exactly 'active)
      (Exactly 'hibernated)
      (Exactly 'released)))

(define-type PressureLevelSymbol
  (Or (Exactly 'nominal)
      (Exactly 'warn)
      (Exactly 'critical)))

(define-type (S64VectorType @ Type.)
  identity: 'std/lease/s64vector
  .element?: s64vector?)

(define-type ResourceVectorType
  (Or S64VectorType (List NonNegativeInt)))

(define-type LeaseHolderIdType
  (Or Symbol String Integer))

(define-type (LeaseHandleType @ Type.)
  identity: 'std/lease/handle
  .element?: lease-handle?)

(define-type (LeaseDecisionType @ Type.)
  identity: 'std/lease/decision
  .element?: lease-decision?)

(define-type (LeaseLedgerType @ Type.)
  identity: 'std/lease/ledger
  .element?: (lambda (x) (or (LeaseLedgerIface? x) (is-LeaseLedgerIface? x))))

(define-type (LeasePolicyIfaceType @ Type.)
  identity: 'std/lease/policy-iface
  .element?: (lambda (x) (or (LeasePolicyIface? x) (is-LeasePolicyIface? x))))

(define-type LeaseReleaseFnType
  (.cc Function. inputs: [LeaseHandleType] outputs: [Unit]))

(define-type LeaseStatEntryType
  (Pair Symbol NonNegativeInt))

;; Open composable Record contract for all `Std.Lease` admission policies.
(define-type LeasePolicyRecord
  (.cc (.mix (Record policy-name: [Symbol]
                     max-dims: [PositiveInt]
                     require-epoch-match?: [Bool]
                     reject-critical-pressure?: [Bool])
             EngineProtocolContract)
       identity: 'std/lease/policy-record))

;; Open composable Record contract for bounded lease domain engines.
(define-type LeaseDomainRecord
  (.cc (.mix (Record domain-name: [Symbol]
                     default-dims: [PositiveInt]
                     default-policy: [LeasePolicyRecord])
             EngineProtocolContract)
       identity: 'std/lease/domain-record))

;; Sealed `Record` + `Function.` Yuanxu Scope Contract for `Std.Lease`.
(define-type StdLeaseScopeType
  (.cc (Record prototypes:
               [(.cc (Record lease-policy-base: [LeasePolicyRecord]
                             headroom-protected-policy: [LeasePolicyRecord]
                             epoch-fenced-policy: [LeasePolicyRecord]
                             single-primary-mutex-policy: [LeasePolicyRecord]
                             bounded-lease-ledger-base: [LeaseDomainRecord]
                             lease-telemetry-collector: [TelemetryCollectorRecord])
                     sealed: #t)]
               types:
               [(.cc (Record lease-state-symbol: [Type]
                             pressure-level-symbol: [Type]
                             resource-vector: [Type]
                             lease-handle: [Type]
                             lease-decision: [Type]
                             lease-ledger: [Type]
                             lease-policy-record: [Type]
                             lease-domain-record: [Type])
                     sealed: #t)]
               generics:
               [(.cc (Record lease-admissible?: [(.cc Function.
                                                      inputs: [LeasePolicyRecord LeaseLedgerType ResourceVectorType ProtocolContextType]
                                                      outputs: [Bool])]
                             lease-diagnostics: [(.cc Function.
                                                      inputs: [LeasePolicyRecord LeaseLedgerType ResourceVectorType ProtocolContextType]
                                                      outputs: [(List DiagnosticEntryType)])]
                             lease-reclaim-vector: [(.cc Function.
                                                         inputs: [LeasePolicyRecord LeaseHandleType]
                                                         outputs: [S64VectorType])]
                             lease-on-release!: [(.cc Function.
                                                      inputs: [LeasePolicyRecord LeaseHandleType]
                                                      outputs: [Unit])])
                     sealed: #t)]
               ledger:
               [(.cc (Record make: [(.cc Function.
                                         inputs: [ResourceVectorType]
                                         optional: [LeasePolicyRecord (OrFalse LeaseReleaseFnType) Symbol]
                                         outputs: [LeaseLedgerType])]
                             acquire!: [(.cc Function.
                                             inputs: [LeaseLedgerType LeaseHolderIdType ResourceVectorType]
                                             optional: [(OrFalse NonNegativeInt) ProtocolContextType]
                                             outputs: [LeaseDecisionType])]
                             release!: [(.cc Function. inputs: [LeaseLedgerType LeaseHandleType] outputs: [Bool])]
                             hibernate!: [(.cc Function.
                                               inputs: [LeaseLedgerType LeaseHandleType]
                                               optional: [(OrFalse ResourceVectorType)]
                                               outputs: [Bool])]
                             rehydrate!: [(.cc Function.
                                               inputs: [LeaseLedgerType LeaseHandleType]
                                               optional: [ProtocolContextType]
                                               outputs: [Bool])]
                             conserved?: [(.cc Function. inputs: [LeaseLedgerType] outputs: [Bool])]
                             bump-epoch!: [(.cc Function. inputs: [LeaseLedgerType] outputs: [NonNegativeInt])]
                             close!: [(.cc Function. inputs: [LeaseLedgerType] outputs: [NonNegativeInt])]
                             stats: [(.cc Function. inputs: [LeaseLedgerType] outputs: [(List LeaseStatEntryType)])]
                             make-collector: [(.cc Function.
                                                   inputs: [Symbol LeaseLedgerType]
                                                   outputs: [TelemetryCollectorRecord])])
                     sealed: #t)])
       identity: 'std/lease-scope
       sealed: #t))
