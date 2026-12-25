;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Yuanxu Standard Library Record Contracts & Types
;;; (`std/contracts/types.ss`).
;;;
;;; Single source of truth for canonical domain symbols, native Gerbil
;;; `:std/interface` behavioral contracts (`AlgorithmEngineIface`), sealed
;;; lifecycle results (`lifecycle-result`), composable `:clan/poo/type`
;;; `Record` + `.mix` + `Function.` algebraic contracts (ZERO unsafe `Any`),
;;; and Yuanxu `Record`-based feature scope contract builders.

(import :std/interface
        (only-in :clan/poo/object .cc .mix object? force-object)
        (only-in :clan/poo/type
                 define-type Type Type. Function. Record
                 Object Symbol String Bool Unit Keyword List Pair Or OrFalse Exactly)
        (only-in :clan/poo/number Integer Real)
        (only-in :clan/poo/mop ClosGenericProtocol ClosMethodBundle ClosGenericFunction))

(export
  positive-finite-real?
  non-negative-finite-real?
  unit-interval-real?
  quant-dtype-symbol?
  accumulator-precision-symbol?
  PositiveInt
  NonNegativeInt
  PositiveReal
  NonNegativeReal
  UnitIntervalReal
  QuantDtypeSymbol
  AccumulatorPrecisionSymbol
  ScalarValueType
  ProcedureType
  HashTableType
  VectorType
  StructRecordType
  DomainValueType
  DiagnosticEntryType
  FieldOffsetEntryType
  FieldMaskEntryType
  SlotBindingPairType
  ProtocolContextType
  WireDTypeInputType
  QuantBlockSpecType
  SlotTraceThunkType
  SlotTraceResultType
  AlgorithmEngineIface
  AlgorithmEngineIface?
  is-AlgorithmEngineIface?
  AlgorithmEngineIface-feature-name
  AlgorithmEngineIface-implementation-name
  AlgorithmEngineIface-zero-ulp-exact?
  AlgorithmEngineIface-describe
  (struct-out lifecycle-result)
  LifecycleResultType
  AlgorithmContract
  AlgorithmRecordType
  EngineProtocolContract
  StillSlabSchemaContract
  make-feature-scope-contract
  StdContractsScopeType)

(def (positive-finite-real? x) => :boolean
  (if (and (real? x) (finite? x) (> x 0.0)) #t #f))

(def (non-negative-finite-real? x) => :boolean
  (if (and (real? x) (finite? x) (>= x 0.0)) #t #f))

(def (unit-interval-real? x) => :boolean
  (if (and (real? x) (finite? x) (>= x 0.0) (<= x 1.0)) #t #f))

(def (quant-dtype-symbol? x) => :boolean
  (if (memq x '(q4_0 q5_0 q8_0 q4_k q5_k q6_k iq4_xs bf16 ptq1_0 f32)) #t #f))

(def (accumulator-precision-symbol? x) => :boolean
  (if (memq x '(fp32-zero-ulp fp16-high-throughput)) #t #f))

(def (%non-empty-symbol? x) => :boolean
  (if (and (symbol? x) (fx> (string-length (symbol->string x)) 0)) #t #f))

(define-type (PositiveInt @ Type.)
  identity: 'std/positive-int
  .element?: (lambda (x) (and (exact-integer? x) (> x 0))))

(define-type (NonNegativeInt @ Type.)
  identity: 'std/non-negative-int
  .element?: (lambda (x) (and (exact-integer? x) (>= x 0))))

(define-type (PositiveReal @ Type.)
  identity: 'std/positive-real
  .element?: positive-finite-real?)

(define-type (NonNegativeReal @ Type.)
  identity: 'std/non-negative-real
  .element?: non-negative-finite-real?)

(define-type (UnitIntervalReal @ Type.)
  identity: 'std/unit-interval-real
  .element?: unit-interval-real?)

(define-type QuantDtypeSymbol
  (Or (Exactly 'q4_0)
      (Exactly 'q5_0)
      (Exactly 'q8_0)
      (Exactly 'q4_k)
      (Exactly 'q5_k)
      (Exactly 'q6_k)
      (Exactly 'iq4_xs)
      (Exactly 'bf16)
      (Exactly 'ptq1_0)
      (Exactly 'f32)))

(define-type AccumulatorPrecisionSymbol
  (Or (Exactly 'fp32-zero-ulp)
      (Exactly 'fp16-high-throughput)))

;; Strict algebraic domain value types — ZERO `Any` escape hatches.
(define-type ScalarValueType
  (Or Bool Symbol String Integer Real))

(define-type (ProcedureType @ Type.)
  identity: 'std/procedure
  .element?: procedure?)

(define-type (HashTableType @ Type.)
  identity: 'std/hash-table
  .element?: hash-table?)

(define-type (VectorType @ Type.)
  identity: 'std/vector
  .element?: (lambda (x)
               (or (vector? x) (u8vector? x) (f32vector? x)
                   (f64vector? x) (s32vector? x) (u64vector? x))))

(define-type (StructRecordType @ Type.)
  identity: 'std/struct-record
  .element?: (lambda (x) (and (##structure? x) (not (object? x)))))

(define-type DomainValueType
  (Or ScalarValueType ProcedureType Object Type StructRecordType VectorType HashTableType))

(define-type DiagnosticEntryType
  (Pair Symbol (Or ScalarValueType (List ScalarValueType))))

(define-type FieldOffsetEntryType
  (Pair Symbol NonNegativeInt))

(define-type FieldMaskEntryType
  (Pair Symbol PositiveInt))

(define-type SlotBindingPairType
  (Pair Symbol DomainValueType))

(define-type ProtocolContextType
  (Or Object (List DiagnosticEntryType) HashTableType))

(define-type WireDTypeInputType
  (Or Integer Symbol))

(define-type QuantBlockSpecType
  (Pair PositiveInt PositiveInt))

;; Native Gerbil `:std/interface` O(1) vtable contract for typed engine structs.
(interface AlgorithmEngineIface
  (feature-name) => :symbol
  (implementation-name) => :symbol
  (zero-ulp-exact?) => :boolean
  (describe) => :list)

;; Sealed result record produced by `epistemic-lifecycle` CLOS combination.
(defstruct lifecycle-result
  ((admitted?   :- :boolean)
   (reason      :- :symbol)
   value
   (diagnostics :- :list))
  final: #t
  transparent: #t)

(define-type (LifecycleResultType @ Type.)
  identity: 'std/lifecycle-result
  .element?: lifecycle-result?)

(define-type SlotTraceThunkType
  (.cc Function. inputs: [] outputs: [DomainValueType]))

(define-type SlotTraceResultType
  (Pair DomainValueType (List Symbol)))

;; ============================================================================
;; Composable `:clan/poo/type` `Record` Contracts (Open Subtyping + `.mix`)
;; ============================================================================

;; Base Record contract satisfied by every registered algorithm prototype:
;; canonical Feature Name + Implementation Name + explicit 0-ULP exactness flag.
(define-type AlgorithmContract
  (.cc (Record feature-name: [Symbol]
               implementation-name: [Symbol]
               zero-ulp-exact?: [Bool])
       identity: 'kontinuum.std.algorithm-contract))

;; Composed Record contract extending `AlgorithmContract` with MOP protocol metadata.
;; Canonical alias for open `Record` algorithm contract.
(def AlgorithmRecordType AlgorithmContract)

(define-type EngineProtocolContract
  (.cc (.mix (Record mop-protocol-version: [PositiveInt])
             AlgorithmContract)
       identity: 'kontinuum.std.engine-protocol-contract))

;; Composed Record contract satisfied by every `define-still-slab-schema` prototype.
(define-type StillSlabSchemaContract
  (.cc (.mix (Record cacheline-bytes: [PositiveInt]
                     stride-words: [PositiveInt]
                     pad-words: [NonNegativeInt]
                     field-count: [PositiveInt]
                     field-offsets: [(List FieldOffsetEntryType)]
                     field-masks: [(List FieldMaskEntryType)])
             EngineProtocolContract)
       identity: 'kontinuum.std.still-slab-schema-contract))

;; `Record`-based factory eliminating repetitive Yuanxu feature scope boilerplate.
(def (make-feature-scope-contract scope-id slot-name expected-feature expected-impl
                                  required-export-slot: (required-export-slot #f))
  (unless (and (%non-empty-symbol? scope-id)
               (%non-empty-symbol? slot-name)
               (%non-empty-symbol? expected-feature)
               (%non-empty-symbol? expected-impl))
    (error "make-feature-scope-contract: scope-id, slot-name, expected-feature, and expected-impl must be non-empty symbols"
           scope-id slot-name expected-feature expected-impl))
  (unless (or (not required-export-slot) (%non-empty-symbol? required-export-slot))
    (error "make-feature-scope-contract: required-export-slot must be #f or non-empty symbol"
           required-export-slot))
  (let* ((base-feat (Record feature: [(Exactly expected-feature)]
                            implementation: [(Exactly expected-impl)]))
         (feat-rec  (if required-export-slot
                      (.mix (apply Record (list (string->keyword (symbol->string required-export-slot))
                                                [(Or Object ProcedureType StructRecordType)]))
                            base-feat)
                      base-feat)))
    (force-object
      (.cc (apply Record (list (string->keyword (symbol->string slot-name)) [feat-rec]))
           identity: scope-id))))

;; Sealed `Record` + `Function.` Yuanxu Scope Contract for `Std.Contracts`.
(define-type StdContractsScopeType
  (.cc (Record prototypes:
               [(.cc (Record algorithm-engine-base: [EngineProtocolContract]
                             spinlock-memoized-mixin: [EngineProtocolContract]
                             contract-protocol-mixin: [EngineProtocolContract]
                             reactive-config-lens-mixin: [EngineProtocolContract]
                             protocol-bundle-registry: [EngineProtocolContract]
                             serving-regime-base: [EngineProtocolContract]
                             epistemic-serving-regime: [EngineProtocolContract]
                             cold-novelty-serving-regime: [EngineProtocolContract]
                             recurrent-barrier-serving-regime: [EngineProtocolContract])
                     sealed: #t)]
               types:
               [(.cc (Record positive-int: [Type]
                             non-negative-int: [Type]
                             positive-real: [Type]
                             non-negative-real: [Type]
                             unit-interval-real: [Type]
                             quant-dtype-symbol: [Type]
                             accumulator-precision-symbol: [Type]
                             algorithm-contract: [Type]
                             engine-protocol-contract: [Type]
                             still-slab-schema-contract: [Type])
                     sealed: #t)]
               protocols:
               [(.cc (Record std-contract-protocol: [ClosGenericProtocol]
                             engine-contract-admissible?: [(.cc Function. inputs: [Object ProtocolContextType] outputs: [Bool])]
                             engine-capabilities: [(.cc Function. inputs: [Object] outputs: [(List Symbol)])]
                             engine-diagnostics: [(.cc Function. inputs: [Object ProtocolContextType] outputs: [(List DiagnosticEntryType)])]
                             engine-execute: [(.cc Function. inputs: [Object ProtocolContextType] outputs: [LifecycleResultType])]
                             engine-specialize: [(.cc Function. inputs: [Object Object] outputs: [(List DiagnosticEntryType)])]
                             engine-extension-tags: [(.cc Function. inputs: [Object] outputs: [(List Symbol)])]
                             activate-contract-bundle-once!: [(.cc Function. inputs: [Symbol ClosMethodBundle ClosGenericFunction] outputs: [Bool])]
                             contract-bundle-activated?: [(.cc Function. inputs: [Symbol] outputs: [Bool])])
                     sealed: #t)]
               lenses:
               [(.cc (Record trace-slot-dependencies: [(.cc Function. inputs: [SlotTraceThunkType] outputs: [SlotTraceResultType])]
                             derive-prototype-with-lens: [(.cc Function. inputs: [Object Symbol DomainValueType] outputs: [Object])]
                             derive-prototype-with-slots: [(.cc Function. inputs: [Object (List SlotBindingPairType)] outputs: [Object])]
                             causal-cone-affected?: [(.cc Function. inputs: [(List Symbol) (List Symbol)] outputs: [Bool])])
                     sealed: #t)]
               make-feature-scope-contract: [(.cc Function. inputs: [Symbol Symbol Symbol Symbol]
                                                  rest: (Or Keyword Symbol Bool)
                                                  outputs: [Type])]
               ggml-wire-dtype->symbol: [(.cc Function. inputs: [WireDTypeInputType] outputs: [Symbol])]
               symbol->ggml-wire-dtype: [(.cc Function. inputs: [Symbol] outputs: [Integer])]
               quant-dtype-block-spec: [(.cc Function. inputs: [Symbol] outputs: [QuantBlockSpecType])]
               quant-dtype-bytes-per-weight: [(.cc Function. inputs: [Symbol] outputs: [PositiveReal])])
       identity: 'std/contracts-scope
       sealed: #t))

;; Eagerly materialize all foundational POO contract types at module load time
;; so concurrent multicore readers never race on lazy slot memoization.
(for-each force-object
  (list PositiveInt
        NonNegativeInt
        PositiveReal
        NonNegativeReal
        UnitIntervalReal
        QuantDtypeSymbol
        AccumulatorPrecisionSymbol
        ScalarValueType
        ProcedureType
        HashTableType
        VectorType
        StructRecordType
        DomainValueType
        DiagnosticEntryType
        FieldOffsetEntryType
        FieldMaskEntryType
        SlotBindingPairType
        ProtocolContextType
        WireDTypeInputType
        QuantBlockSpecType
        LifecycleResultType
        SlotTraceThunkType
        SlotTraceResultType
        AlgorithmContract
        EngineProtocolContract
        StillSlabSchemaContract
        StdContractsScopeType))
