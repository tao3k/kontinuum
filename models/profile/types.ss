;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Strictly Typed Gerbil-POO Profile Contract for `Models/profile`
;;; (ZERO `Any` / `:t` types). Every model config (e.g. `models/qwen35`)
;;; is simply a declarative POO config object checked by `ModelProfileContract`.

(import (only-in :clan/poo/object .cc .o .@ object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol Object List element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/profiles/inference/weight-binding-core)

(export FfnKindSymbol
        PlanBackendSymbol
        PlanRegimeSymbol
        WeightBindingEntryType
        CompiledWeightBindingTableType
        CompiledPlanType
        ModelProfileContract
        ModelProfileConfigType
        ModelProfileScopeType)

(define-type FfnKindSymbol (Or (Exactly 'dense-swiglu) (Exactly 'sparse-moe)))

(define-type PlanBackendSymbol
  (Or (Exactly 'cpu-portable) (Exactly 'apple-metal) (Exactly 'cuda-sm90)))

(define-type PlanRegimeSymbol
  (Or (Exactly 'decode) (Exactly 'prefill) (Exactly 'mixed)))

(define-type (WeightBindingEntryType @ Type.)
  .element?: weight-binding-entry?)

(define-type (CompiledWeightBindingTableType @ Type.)
  .element?: compiled-weight-binding-table?)

(define-type (CompiledPlanType @ Type.)
  .element?: compiled-plan?)

(define-type (NonEmptyWeightBindingsConstraint @ Type.)
  .element?: (lambda (v) (and (object? v) (pair? (.@ v weight-bindings)))))

;; Single module Profile Contract every declarative model config must satisfy.
(def ModelProfileContract
  (.cc ObjectContract.
       identity: 'kontinuum.model-profile
       extra-fields: 'delegate
       constraints: (list NonEmptyWeightBindingsConstraint)
       responsibilities:
       (.o profile-id: Symbol
           attention-kind: AttentionKindSymbol
           ffn-kind: FfnKindSymbol
           state-kind: StateKindSymbol
           default-rope-neox?: Bool
           ssm-q-scale-inv-sqrt?: Bool
           force-q-gate?: Bool
           explicit-rope-policy?: Bool
           explicit-ssm-q-scale?: Bool
           weight-bindings: (List WeightBindingEntryType))))

(define-type (ModelProfileConfigType @ Type.)
  .element?: (lambda (x) (element? ModelProfileContract x)))

(define-type (PatchAlistType @ Type.)
  .element?: list?)

(define-type ModelProfileScopeType
  (.cc (Record ModelProfile.: [ModelProfileConfigType]
               derive-model-profile:
                 [(.cc Function. inputs: [ModelProfileConfigType PatchAlistType] outputs: [ModelProfileConfigType])]
               lower-model-profile:
                 [(.cc Function. inputs: [ModelProfileConfigType Integer] outputs: [CompiledWeightBindingTableType])]
               lower-model-plan:
                 [(.cc Function.
                       inputs: [ModelProfileConfigType Integer PlanBackendSymbol Bool PlanRegimeSymbol Integer]
                       outputs: [CompiledPlanType])])
       identity: 'models-profile/scope
       sealed: #t))
