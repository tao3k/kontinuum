;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Top-Level `Std.Protocols` Native `:clan/poo/type` Records,
;;; `.mix` Composition, `Function.` Signatures, `sealed: #t` Scopes & Gerbil Interfaces
;;; (`std/protocols/types.ss`, ADR-0202 Wave-15).
;;;
;;; Combines:
;;;   - Gerbil v0.19 native `interface` contracts (compile-time unboxed `using` dispatch)
;;;   - Native `:clan/poo/type` `Record` + `.mix` composition + `Function.` signatures
;;;     + `sealed: #t` scope contracts (zero ad-hoc manual `.has?` chains!)
;;;   - Native composed `Record` contracts for `.new/checked` (ZERO `ObjectContract.`, ZERO `Any`)
;;;
;;; Strictly ZERO C/FFI imports.

(import :std/sync/atomic
        (only-in :clan/poo/object .cc .mix force-object)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/type define-type Type Type. Function. Record Object Symbol Bool Exactly List Or OrFalse)
        (only-in :clan/poo/mop ClosGenericFunction)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/telemetry/types)

(export
  ;; Gerbil v0.19 native interfaces (for unboxed `(using (x :- Iface) ...)`)
  (interface-out Lowerable)
  (interface-out StagedWireCodec)
  (interface-out EpistemicStage)
  (interface-out TelemetryObservable)
  ;; Reusable POO atomic domain types (ZERO `Any`)
  NonDefaultComponentSymbol
  NonDefaultStageSymbol
  ZeroFfiTrueType
  StageRunnerFnType
  ClosGenericRefType
  ClosDispatchCacheType
  ClosDispatchFastFnType
  ClosDispatchResolverFnType
  EpistemicStageHandleType
  ;; Composable native `:clan/poo/type` Records (open for `.mix` + sealed snapshots)
  ProtocolComponentRecordType
  ProtocolComponentSealedRecordType
  PipelineStageRecordType
  PipelineStageSealedRecordType
  ;; Native Record contracts (for `.new/checked`, replacing legacy `ObjectContract.`)
  ProtocolComponentContract
  PipelineStageContract
  ;; Lock-Free Atomic CLOS Epoch Mirror (`ADR-0203` Wave-16)
  +clos-initial-epoch+
  non-empty-symbol?
  clos-epoch-registered?
  clos-epoch-box-if-present
  clos-epoch-box-for
  clos-current-epoch
  clos-bump-epoch!
  clos-epoch-registry-size
  ;; Sealed Yuanxu DI Scope Contracts (`Record` + `Function.` + `sealed: #t`)
  StdProtocolsPrototypesType
  StdProtocolsClassesType
  StdProtocolsGenericsType
  StdProtocolsDispatchCacheType
  StdProtocolsDescriptorsType
  StdProtocolsScopeType)

;; -------------------------------------------------------------------------
;; 1. Gerbil v0.19 Native Interfaces (Plane-3 Zero-Reflection Dispatch)
;; -------------------------------------------------------------------------

(interface Lowerable
  (lower-snapshot))

(interface StagedWireCodec
  (encode-into dst off vals) => :fixnum
  (encode-u8 vals) => :u8vector
  (slot-count) => :fixnum
  (min-bytes) => :fixnum)

(interface EpistemicStage
  (stage-name) => :symbol
  (stage-run ctx))

(interface TelemetryObservable
  (telemetry-walist))

;; -------------------------------------------------------------------------
;; 2. Native `:clan/poo/type` Composable `Record` + `.mix` + `Function.` Types
;; -------------------------------------------------------------------------

(def (non-empty-symbol? x) => :boolean
  (if (and (symbol? x) (fx> (string-length (symbol->string x)) 0)) #t #f))

(define-type (NonDefaultComponentSymbol @ Type.)
  identity: 'std/non-default-component-symbol
  .element?: (lambda (x) (and (non-empty-symbol? x) (not (eq? x 'unspecified-component)))))

(define-type (NonDefaultStageSymbol @ Type.)
  identity: 'std/non-default-stage-symbol
  .element?: (lambda (x) (and (non-empty-symbol? x) (not (eq? x 'unspecified-stage)))))

(define-type ZeroFfiTrueType
  (Exactly #t))

(define-type StageRunnerFnType
  (.cc Function. inputs: [ProtocolContextType] outputs: [DomainValueType]))
(define-type ClosGenericRefType
  (Or ClosGenericFunction Object))

(define-type ClosDispatchCacheType
  StructRecordType)

(define-type ClosDispatchFastFnType
  (.cc Function. inputs: [Symbol Object ProtocolContextType] outputs: [DomainValueType]))

(define-type ClosDispatchResolverFnType
  (.cc Function. inputs: [ClosGenericRefType Integer] outputs: [ClosDispatchFastFnType]))

;; Fail-closed interface contract: accepts ONLY real `EpistemicStage` instances or
;; structures implementing the `EpistemicStage` interface (removes arbitrary `##structure?` bypass).
(define-type (EpistemicStageHandleType @ Type.)
  identity: 'std/protocols/epistemic-stage-handle
  .element?: (lambda (x) (if (or (EpistemicStage? x) (is-EpistemicStage? x)) #t #f)))

;; Open base Record composed via `.mix` onto `AlgorithmRecordType` (`Std.Contracts`)!
(define-type ProtocolComponentRecordType
  (.cc (.mix (Record component-id: [NonDefaultComponentSymbol]
                     protocol-version: [PositiveInt]
                     zero-ffi?: [ZeroFfiTrueType])
             AlgorithmRecordType)
       identity: 'std/protocol-component-record))

;; Strict `sealed: #t` Record for closed configuration payloads / data snapshots!
(define-type ProtocolComponentSealedRecordType
  (.cc ProtocolComponentRecordType
       identity: 'std/protocol-component-sealed-record
       sealed: #t))

;; Composed open Record via `.mix` for pipeline stages (with `Function.` `.execute` signature)!
(define-type PipelineStageRecordType
  (.cc (.mix (Record stage-id: [NonDefaultStageSymbol]
                     deterministic?: [Bool]
                     .execute: [StageRunnerFnType])
             ProtocolComponentRecordType)
       identity: 'std/pipeline-stage-record))

(define-type PipelineStageSealedRecordType
  (.cc PipelineStageRecordType
       identity: 'std/pipeline-stage-sealed-record
       sealed: #t))

;; -------------------------------------------------------------------------
;; 3. Native Composed `Record` Contracts (replaces legacy `ObjectContract.`)
;; -------------------------------------------------------------------------

(def ProtocolComponentContract
  ProtocolComponentRecordType)

(def PipelineStageContract
  PipelineStageRecordType)

;; -------------------------------------------------------------------------
;; 3.5 Lock-Free Atomic CLOS Epoch Mirror (`ADR-0203` Wave-16)
;; -------------------------------------------------------------------------
;;
;; Mirrors per-generic CLOS method-extension epochs in unboxed `atomic-fxbox`
;; cells so steady-state `clos-gen-cache-call-fast!` checks a single acquire
;; load (`##fx=`) in `< 50 ns` instead of invoking POO slot reflection (`68 µs`).

(def +clos-initial-epoch+ 1)

(def %clos-epoch-table-box (make-atomic-box (make-hash-table-eq)))

(def (clos-epoch-box-if-present (gf-name : :symbol))
  (let ((snap (atomic-box-ref %clos-epoch-table-box (memory-order acquire))))
    (hash-get snap gf-name)))

(def (clos-epoch-registered? (gf-name : :symbol)) => :boolean
  (if (clos-epoch-box-if-present gf-name) #t #f))

(def (clos-epoch-registry-size) => :fixnum
  (hash-length (atomic-box-ref %clos-epoch-table-box (memory-order acquire))))

(def (clos-epoch-box-for (gf-name : :symbol))
  (unless (non-empty-symbol? gf-name)
    (error "std/protocols/types: generic function name must be non-empty symbol" gf-name))
  (let* ((snap (atomic-box-ref %clos-epoch-table-box (memory-order acquire)))
         (existing (hash-get snap gf-name)))
    (or existing
        (let ((cand (make-atomic-fxbox +clos-initial-epoch+)))
          (let lp ()
            (let* ((cur (atomic-box-ref %clos-epoch-table-box (memory-order acquire)))
                   (hit (hash-get cur gf-name)))
              (if hit
                hit
                (let ((nxt (hash-copy cur)))
                  (hash-put! nxt gf-name cand)
                  (if (eq? (atomic-box-compare-and-swap! %clos-epoch-table-box cur nxt (memory-order acquire-release)) cur)
                    cand
                    (lp))))))))))

;; Zero-allocation O(1) read-only epoch query: never mutates or leaks entries
;; in `%clos-epoch-table-box` for unregistered generic symbols.
(def (clos-current-epoch (gf-name : :symbol)) => :fixnum
  (unless (non-empty-symbol? gf-name)
    (error "std/protocols/types: generic function name must be non-empty symbol" gf-name))
  (let ((box (clos-epoch-box-if-present gf-name)))
    (if box
      (atomic-fxbox-ref box (memory-order acquire))
      +clos-initial-epoch+)))

(def (clos-bump-epoch! (gf-name : :symbol)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (clos-epoch-box-for gf-name) 1 (memory-order acquire-release)) 1))

;; -------------------------------------------------------------------------
;; 4. Sealed Yuanxu DI Scope Contracts (`Record` + `Function.` + `sealed: #t`)
;; -------------------------------------------------------------------------

(define-type StdProtocolsPrototypesType
  (.cc (Record protocol-component-base: [Object]
               lowered-snapshot-mixin: [Object]
               pipeline-stage-base: [Object])
       identity: 'std/protocols-prototypes
       sealed: #t))

(define-type StdProtocolsClassesType
  (.cc (Record protocol-component: [Type]
               pipeline-stage: [Type]
               make-checked-protocol-class: [(.cc Function. inputs: [Object Object] outputs: [Type])])
       identity: 'std/protocols-classes
       sealed: #t))

(define-type StdProtocolsGenericsType
  (.cc (Record protocol-component-id: [(.cc Function. inputs: [Object] outputs: [Symbol])]
               protocol-validated: [(.cc Function. inputs: [Object] outputs: [Object])]
               lower-protocol: [(.cc Function. inputs: [Symbol Object] outputs: [DomainValueType])]
               execute-stage-for-regime: [(.cc Function. inputs: [Symbol Object ProtocolContextType] outputs: [DomainValueType])])
       identity: 'std/protocols-generics
       sealed: #t))

(define-type StdProtocolsDispatchCacheType
  (.cc (Record make: [(.cc Function. inputs: [Symbol ClosDispatchResolverFnType] outputs: [ClosDispatchCacheType])]
               call-fast!: [(.cc Function. inputs: [ClosDispatchCacheType Symbol Object ProtocolContextType] outputs: [DomainValueType])]
               sync!: [(.cc Function. inputs: [ClosDispatchCacheType] outputs: [Bool])]
               generation: [(.cc Function. inputs: [ClosDispatchCacheType] outputs: [Integer])]
               epoch: [(.cc Function. inputs: [ClosDispatchCacheType] outputs: [Integer])]
               bump-epoch!: [(.cc Function. inputs: [Symbol] outputs: [Integer])]
               hits: [(.cc Function. inputs: [ClosDispatchCacheType] outputs: [Integer])]
               misses: [(.cc Function. inputs: [ClosDispatchCacheType] outputs: [Integer])]
               refreshes: [(.cc Function. inputs: [ClosDispatchCacheType] outputs: [Integer])]
               make-cached-stage: [(.cc Function. inputs: [Symbol Symbol ClosDispatchCacheType Symbol Object]
                                         optional: [(OrFalse TelemetrySinkType) Integer]
                                         outputs: [EpistemicStageHandleType])])
       identity: 'std/protocols-dispatch-cache
       sealed: #t))

(define-type StdProtocolsDescriptorsType
  (.cc (Record protocol-component-record: [Type]
               protocol-component-sealed: [Type]
               pipeline-stage-record: [Type]
               pipeline-stage-sealed: [Type]
               protocol-component-contract: [Object]
               pipeline-stage-contract: [Object])
       identity: 'std/protocols-descriptors
       sealed: #t))

(define-type StdProtocolsScopeType
  (.cc (Record prototypes: [StdProtocolsPrototypesType]
               classes: [StdProtocolsClassesType]
               generics: [StdProtocolsGenericsType]
               dispatch-cache: [StdProtocolsDispatchCacheType]
               types: [StdProtocolsDescriptorsType])
       identity: 'std/protocols-scope
       sealed: #t))

;; Eagerly realize all exported POO types at load time to eliminate lazy-thunk
;; contention across multicore callers and make first-use O(1).
(for-each force-object
          (list NonDefaultComponentSymbol
                NonDefaultStageSymbol
                ZeroFfiTrueType
                StageRunnerFnType
                ClosGenericRefType
                ClosDispatchCacheType
                ClosDispatchFastFnType
                ClosDispatchResolverFnType
                EpistemicStageHandleType
                ProtocolComponentRecordType
                ProtocolComponentSealedRecordType
                PipelineStageRecordType
                PipelineStageSealedRecordType
                StdProtocolsPrototypesType
                StdProtocolsClassesType
                StdProtocolsGenericsType
                StdProtocolsDispatchCacheType
                StdProtocolsDescriptorsType
                StdProtocolsScopeType))
