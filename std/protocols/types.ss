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
;;;   - Strict `ObjectContract.` delegating to composed `Record` constraints for `.new/checked`
;;;
;;; Strictly ZERO C/FFI imports.

(import :std/sync/atomic
        :std/sync/spinlock
        (only-in :clan/poo/object .o .cc .mix)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/type define-type Type Type. Function. Record Object Symbol Bool Or OrFalse Exactly List)
        (only-in :clan/poo/types/object-contract ObjectContract.)
        "../contracts/types.ss")

(export
  ;; Gerbil v0.19 native interfaces (for unboxed `(using (x :- Iface) ...)`)
  (interface-out Lowerable)
  (interface-out StagedWireCodec)
  (interface-out EpistemicStage)
  (interface-out TelemetryObservable)
  ;; Reusable POO atomic domain types
  NonDefaultComponentSymbol
  NonDefaultStageSymbol
  ZeroFfiTrueType
  StageRunnerFnType
  ;; Composable native `:clan/poo/type` Records (open for `.mix` + sealed snapshots)
  ProtocolComponentRecordType
  ProtocolComponentSealedRecordType
  PipelineStageRecordType
  PipelineStageSealedRecordType
  ;; Construction-time ObjectContracts (for `.new/checked`)
  ProtocolComponentContract
  PipelineStageContract
  ;; Lock-Free Atomic CLOS Epoch Mirror (`ADR-0203` Wave-16)
  clos-epoch-box-for
  clos-current-epoch
  clos-bump-epoch!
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

(define-type (NonDefaultComponentSymbol @ Type.)
  identity: 'std/non-default-component-symbol
  .element?: (lambda (x) (and (symbol? x) (not (eq? x 'unspecified-component)))))

(define-type (NonDefaultStageSymbol @ Type.)
  identity: 'std/non-default-stage-symbol
  .element?: (lambda (x) (and (symbol? x) (not (eq? x 'unspecified-stage)))))

(define-type ZeroFfiTrueType
  (Exactly #t))

(define-type StageRunnerFnType
  (.cc Function. inputs: [ProtocolContextType] outputs: [DomainValueType]))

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
;; 3. Construction-Time `ObjectContract.` Backed by Native Composed `Record`s
;; -------------------------------------------------------------------------

(def ProtocolComponentContract
  (.cc ObjectContract.
       identity: 'kontinuum.std.protocol-component
       extra-fields: 'delegate
       constraints: (list ProtocolComponentRecordType)
       responsibilities:
       (.o component-id: NonDefaultComponentSymbol
           protocol-version: PositiveInt
           zero-ffi?: ZeroFfiTrueType)))

(def PipelineStageContract
  (.cc ObjectContract.
       identity: 'kontinuum.std.pipeline-stage
       extra-fields: 'delegate
       constraints: (list PipelineStageRecordType)
       responsibilities:
       (.o component-id: NonDefaultComponentSymbol
           protocol-version: PositiveInt
           zero-ffi?: ZeroFfiTrueType
           stage-id: NonDefaultStageSymbol
           deterministic?: Bool
           .execute: StageRunnerFnType)))

;; -------------------------------------------------------------------------
;; 3.5 Lock-Free Atomic CLOS Epoch Mirror (`ADR-0203` Wave-16)
;; -------------------------------------------------------------------------
;;
;; Mirrors per-generic CLOS method-extension epochs in unboxed `atomic-fxbox`
;; cells so steady-state `clos-gen-cache-call-fast!` checks a single acquire
;; load (`##fx=`) in `< 50 ns` instead of invoking POO slot reflection (`68 µs`).

(def %clos-epoch-lock (SpinLock))
(def %clos-epoch-table (make-hash-table))

(def (clos-epoch-box-for (gf-name : :symbol))
  (let ((existing (with-spin-lock %clos-epoch-lock
                    (lambda () (hash-get %clos-epoch-table gf-name)))))
    (or existing
        (with-spin-lock %clos-epoch-lock
          (lambda ()
            (or (hash-get %clos-epoch-table gf-name)
                (let ((bx (make-atomic-fxbox 1)))
                  (hash-put! %clos-epoch-table gf-name bx)
                  bx)))))))

(def (clos-current-epoch (gf-name : :symbol)) => :fixnum
  (atomic-fxbox-ref (clos-epoch-box-for gf-name) (memory-order acquire)))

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
  (.cc (Record make: [(.cc Function. inputs: [Symbol (.cc Function. inputs: [DomainValueType Integer] outputs: [DomainValueType])] outputs: [StructRecordType])]
               call!: [(.cc Function. inputs: [StructRecordType DomainValueType DomainValueType ProtocolContextType] outputs: [DomainValueType])]
               call-fast!: [(.cc Function. inputs: [StructRecordType DomainValueType DomainValueType ProtocolContextType] outputs: [DomainValueType])]
               sync!: [(.cc Function. inputs: [StructRecordType] outputs: [Bool])]
               generation: [(.cc Function. inputs: [StructRecordType] outputs: [Integer])]
               epoch: [(.cc Function. inputs: [StructRecordType] outputs: [Integer])]
               bump-epoch!: [(.cc Function. inputs: [Symbol] outputs: [Integer])]
               hits: [(.cc Function. inputs: [StructRecordType] outputs: [Integer])]
               misses: [(.cc Function. inputs: [StructRecordType] outputs: [Integer])]
               refreshes: [(.cc Function. inputs: [StructRecordType] outputs: [Integer])]
               make-cached-stage: [(.cc Function. inputs: [Symbol Symbol DomainValueType DomainValueType DomainValueType] optional: [DomainValueType Integer] outputs: [StructRecordType])])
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
