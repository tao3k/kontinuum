;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level `Std.Codec` Native `:clan/poo/type` `Record` + `.mix` + `Function.`
;;; + `sealed: #t` Contracts & Plane-3 Staged Plan Descriptor
;;; (`std/codec/types.ss`, ADR-0202 Wave-15).
;;;
;;; Strictly ZERO C/FFI imports.

(import (only-in :clan/poo/object .cc .mix)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/type define-type Type Type. Function. Record Object Symbol String Bool Or Exactly List)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/protocols/types)

(export
  +SLOT-KIND-STR+
  +SLOT-KIND-FX+
  +SLOT-KIND-BOOL+
  slot-kind-symbol->code
  slot-kind-code->symbol
  nonempty-codec-symbol?
  staged-json-plan-valid?
  (struct-out staged-json-plan)
  ;; Native `:clan/poo/type` domain descriptors (ZERO `Any`)
  WireFormatSymbol
  NonDefaultCodecSymbol
  SlotSpecListType
  U8VectorType
  StagedJsonPlanType
  SlotScalarValueType
  SlotValuesInputType
  SlotPlaceholderFnType
  SchemaNodeType
  SchemaBuilderFnType
  ;; Composable `Record` via `.mix` onto `ProtocolComponentRecordType` + `sealed: #t`
  StagedCodecRecordType
  StagedCodecSealedRecordType
  StagedCodecContract
  ;; Sealed Yuanxu DI Scope Contracts
  StdCodecPrototypesType
  StdCodecClassesType
  StdCodecGenericsType
  StdCodecCompilerType
  StdCodecDescriptorsType
  StdCodecScopeType)

(def +SLOT-KIND-STR+  0)
(def +SLOT-KIND-FX+   1)
(def +SLOT-KIND-BOOL+ 2)

(def (slot-kind-symbol->code (sym : :symbol)) => :fixnum
  (cond
    ((or (eq? sym 'str)  (eq? sym ':str))  +SLOT-KIND-STR+)
    ((or (eq? sym 'fx)   (eq? sym ':fx))   +SLOT-KIND-FX+)
    ((or (eq? sym 'bool) (eq? sym ':bool)) +SLOT-KIND-BOOL+)
    (else (error "unsupported staged-json slot kind" sym))))

(def (slot-kind-code->symbol (code : :fixnum)) => :symbol
  (cond
    ((fx= code +SLOT-KIND-STR+)  'str)
    ((fx= code +SLOT-KIND-FX+)   'fx)
    ((fx= code +SLOT-KIND-BOOL+) 'bool)
    (else 'unknown)))

;; Plane-3 compiled immutable `still` byte-slice plan lowered ONCE at load time
;; from declarative `:std/encoding/json` + `:std/list/walist` schemas.
;; Supports arbitrary slot counts AND repeated slot occurrences across SSE frames!
(defstruct staged-json-plan
  ((codec-id        : :symbol)
   (format          : :symbol)       ;; 'json | 'sse
   (template-slices : :vector)       ;; N+1 immutable `still` u8vectors
   (hole-slot-idxs  : :s64vector)    ;; N hole -> caller arg index [0..K-1]
   (hole-slot-kinds : :s64vector)    ;; N hole -> 0=str, 1=fx, 2=bool
   (slot-names      : :list)         ;; K unique slot names
   (slot-kinds      : :list)         ;; K slot kind symbols ('str | 'fx | 'bool)
   (min-bytes       : :fixnum))      ;; sum of static template bytes
  final: #t)

(def (nonempty-codec-symbol? x) => :boolean
  (if (and (symbol? x)
           (fx> (string-length (symbol->string x)) 0))
    #t #f))

(def (%valid-slot-spec-list? xs)
  (and (list? xs)
       (let lp ((ys xs) (seen '()))
         (cond
           ((null? ys) #t)
           ((not (pair? (car ys))) #f)
           (else
            (let ((nm (caar ys))
                  (kd (cdar ys)))
              (and (nonempty-codec-symbol? nm)
                   (not (memq nm seen))
                   (memq kd '(str fx bool :str :fx :bool))
                   (lp (cdr ys) (cons nm seen)))))))))

(def (staged-json-plan-valid? x) => :boolean
  (if (and (staged-json-plan? x)
           (let* ((cid    (staged-json-plan-codec-id x))
                  (fmt    (staged-json-plan-format x))
                  (slices (staged-json-plan-template-slices x))
                  (h-idxs (staged-json-plan-hole-slot-idxs x))
                  (h-kds  (staged-json-plan-hole-slot-kinds x))
                  (snames (staged-json-plan-slot-names x))
                  (skinds (staged-json-plan-slot-kinds x))
                  (mbytes (staged-json-plan-min-bytes x)))
             (and (nonempty-codec-symbol? cid)
                  (not (eq? cid 'unspecified-codec))
                  (or (eq? fmt 'json) (eq? fmt 'sse))
                  (vector? slices)
                  (s64vector? h-idxs)
                  (s64vector? h-kds)
                  (list? snames)
                  (list? skinds)
                  (fixnum? mbytes)
                  (fx>= mbytes 0)
                  (let* ((nh (s64vector-length h-idxs))
                         (ns (length snames)))
                    (and (fx= (s64vector-length h-kds) nh)
                         (fx= (vector-length slices) (fx+ nh 1))
                         (fx= (length skinds) ns)
                         ;; Unique non-empty slot names + canonical kind symbols
                         (let snlp ((ns-rem snames) (ks-rem skinds) (seen '()))
                           (if (null? ns-rem)
                             #t
                             (let ((nm (car ns-rem)) (kd (car ks-rem)))
                               (and (nonempty-codec-symbol? nm)
                                    (not (memq nm seen))
                                    (or (eq? kd 'str) (eq? kd 'fx) (eq? kd 'bool))
                                    (snlp (cdr ns-rem) (cdr ks-rem) (cons nm seen))))))
                         ;; Every template slice is a u8vector and sum matches min-bytes
                         (let slp ((i 0) (tot 0))
                           (if (fx>= i (vector-length slices))
                             (fx= tot mbytes)
                             (let ((sv (vector-ref slices i)))
                               (and (u8vector? sv)
                                    (slp (fx+ i 1) (fx+ tot (u8vector-length sv)))))))
                         ;; Every hole index is in [0, ns) and kind code matches declared slot kind
                         (let ((kvec (list->vector skinds)))
                           (let hlp ((i 0))
                             (if (fx>= i nh)
                               #t
                               (let ((idx (s64vector-ref h-idxs i))
                                     (kc  (s64vector-ref h-kds i)))
                                 (and (fixnum? idx) (fx>= idx 0) (fx< idx ns)
                                      (fixnum? kc)
                                      (eq? (slot-kind-code->symbol kc) (vector-ref kvec idx))
                                      (hlp (fx+ i 1))))))))))))
    #t #f))

(define-type WireFormatSymbol
  (Or (Exactly 'json)
      (Exactly 'sse)))

(define-type (NonDefaultCodecSymbol @ Type.)
  identity: 'std/non-default-codec-symbol
  .element?: (lambda (x) (and (nonempty-codec-symbol? x) (not (eq? x 'unspecified-codec)))))

(define-type (SlotSpecListType @ Type.)
  identity: 'std/staged-codec-slot-spec-list
  .element?: %valid-slot-spec-list?)

(define-type (U8VectorType @ Type.)
  identity: 'std/u8vector
  .element?: u8vector?)

(define-type (StagedJsonPlanType @ Type.)
  identity: 'std/staged-json-plan
  .element?: staged-json-plan-valid?)

(define-type SlotScalarValueType
  (Or String Integer Bool))

(define-type SlotValuesInputType
  (Or VectorType (List SlotScalarValueType)))

(define-type SlotPlaceholderFnType
  (.cc Function. inputs: [Symbol] outputs: [SlotScalarValueType]))

(define-type SchemaNodeType
  (Or SlotScalarValueType Symbol Object StructRecordType (List DomainValueType)))

(define-type SchemaBuilderFnType
  (.cc Function.
       inputs: [SlotPlaceholderFnType]
       outputs: [SchemaNodeType]))

;; Native `:clan/poo/type` Record composed via `.mix` onto `ProtocolComponentRecordType`!
(define-type StagedCodecRecordType
  (.cc (.mix (Record codec-id: [NonDefaultCodecSymbol]
                     wire-format: [WireFormatSymbol]
                     slot-specs: [SlotSpecListType]
                     .build-schema: [SchemaBuilderFnType])
             ProtocolComponentRecordType)
       identity: 'std/staged-codec-record))

(define-type StagedCodecSealedRecordType
  (.cc StagedCodecRecordType
       identity: 'std/staged-codec-sealed-record
       sealed: #t))

;; Native `Record` contract alias (replaces legacy `ObjectContract.`).
(def StagedCodecContract
  StagedCodecRecordType)

;; -------------------------------------------------------------------------
;; Sealed Yuanxu DI Scope Contracts (`Record` + `Function.` + `sealed: #t`, ZERO `Any`)
;; -------------------------------------------------------------------------

(define-type StdCodecPrototypesType
  (.cc (Record staged-json-codec-base: [Object])
       identity: 'std/codec-prototypes
       sealed: #t))

(define-type StdCodecClassesType
  (.cc (Record staged-json-codec: [Type])
       identity: 'std/codec-classes
       sealed: #t))

(define-type StdCodecGenericsType
  (.cc (Record encode-wire-frame: [(.cc Function. inputs: [WireFormatSymbol Object U8VectorType Integer SlotValuesInputType] outputs: [Integer])])
       identity: 'std/codec-generics
       sealed: #t))

(define-type StdCodecCompilerType
  (.cc (Record make-still-scratch-u8: [(.cc Function. inputs: [] optional: [Integer] outputs: [U8VectorType])]
               compile-json-plan: [(.cc Function. inputs: [Symbol SlotSpecListType SchemaBuilderFnType] outputs: [StagedJsonPlanType])]
               compile-sse-plan: [(.cc Function. inputs: [Symbol SlotSpecListType SchemaBuilderFnType] optional: [Bool] outputs: [StagedJsonPlanType])]
               encode-into!: [(.cc Function. inputs: [StagedJsonPlanType U8VectorType Integer SlotValuesInputType] outputs: [Integer])]
               encode-u8: [(.cc Function. inputs: [StagedJsonPlanType SlotValuesInputType] outputs: [U8VectorType])])
       identity: 'std/codec-compiler
       sealed: #t))

(define-type StdCodecDescriptorsType
  (.cc (Record staged-codec-record: [Type]
               staged-codec-sealed: [Type]
               staged-codec-contract: [Object])
       identity: 'std/codec-descriptors
       sealed: #t))

(define-type StdCodecScopeType
  (.cc (Record prototypes: [StdCodecPrototypesType]
               classes: [StdCodecClassesType]
               generics: [StdCodecGenericsType]
               compiler: [StdCodecCompilerType]
               types: [StdCodecDescriptorsType])
       identity: 'std/codec-scope
       sealed: #t))
