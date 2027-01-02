;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Strictly Typed Gerbil-POO Profile Contract for `Models/profile`
;;; (ZERO `Any` / `:t` types). Every model config (e.g. `models/qwen35`)
;;; is simply a declarative POO config object checked by `ModelProfileContract`.

(import (only-in :clan/poo/object .cc .o .@ .has? object? force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol Object List element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/profiles/inference/weight-binding-core)

(export NonEmptyProfileIdSymbol
        FfnKindSymbol
        PlanBackendSymbol
        PlanRegimeSymbol
        WeightBindingEntryType
        CompiledWeightBindingTableType
        CompiledPlanType
        ModelProfileContract
        ModelProfileConfigType
        ModelProfileScopeType
        non-empty-profile-id?
        ffn-kind-symbol?
        plan-backend-symbol?
        plan-regime-symbol?
        weight-bindings-valid?
        model-profile-config-valid?)

(def (non-empty-profile-id? x) => :boolean
  (and (symbol? x) (fx> (string-length (symbol->string x)) 0)))

(def (ffn-kind-symbol? x) => :boolean
  (if (memq x '(dense-swiglu sparse-moe)) #t #f))

(def (plan-backend-symbol? x) => :boolean
  (if (memq x '(cpu-portable apple-metal cuda-sm90)) #t #f))

(def (plan-regime-symbol? x) => :boolean
  (if (memq x '(decode prefill mixed)) #t #f))

(def (weight-bindings-valid? xs) => :boolean
  (if (and (pair? xs)
           (let lp ((rest xs) (cnt 0))
             (cond
              ((null? rest) (fx<= cnt +wbt-max-entries+))
              ((not (pair? rest)) #f)
              (else
               (let ((e (car rest)))
                 (if (and (weight-binding-entry? e)
                          (non-empty-profile-id? (weight-binding-entry-role e))
                          (symbol? (weight-binding-entry-layer-filter e))
                          (symbol? (weight-binding-entry-transform e))
                          (fixnum? (weight-binding-entry-flags e))
                          (fx>= (weight-binding-entry-flags e) 0)
                          (string? (weight-binding-entry-gguf-pat e))
                          (string? (weight-binding-entry-st-pat e))
                          (or (fx> (string-length (weight-binding-entry-gguf-pat e)) 0)
                              (fx> (string-length (weight-binding-entry-st-pat e)) 0))
                          (weight-binding-pattern-safe? (weight-binding-entry-gguf-pat e) 2)
                          (weight-binding-pattern-safe? (weight-binding-entry-st-pat e) 2))
                   (lp (cdr rest) (fx+ cnt 1))
                   #f))))))
    #t #f))

(define-type (NonEmptyProfileIdSymbol @ Type.)
  .element?: non-empty-profile-id?)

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
  .element?:
    (lambda (v)
      (and (object? v)
           (.has? v weight-bindings)
           (weight-bindings-valid? (.@ v weight-bindings)))))

;; Single module Profile Contract every declarative model config must satisfy.
(def ModelProfileContract
  (.cc ObjectContract.
       identity: 'kontinuum.model-profile
       extra-fields: 'delegate
       constraints: (list NonEmptyWeightBindingsConstraint)
       responsibilities:
       (.o profile-id: NonEmptyProfileIdSymbol
           attention-kind: AttentionKindSymbol
           ffn-kind: FfnKindSymbol
           state-kind: StateKindSymbol
           default-rope-neox?: Bool
           ssm-q-scale-inv-sqrt?: Bool
           force-q-gate?: Bool
           explicit-rope-policy?: Bool
           explicit-ssm-q-scale?: Bool
           weight-bindings: (List WeightBindingEntryType))))

(def (model-profile-config-valid? cfg) => :boolean
  (if (element? ModelProfileContract cfg) #t #f))

(define-type (ModelProfileConfigType @ Type.)
  .element?: model-profile-config-valid?)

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

;; Eagerly materialize module-level POO types and contracts for race-free concurrent reads.
(force-object NonEmptyProfileIdSymbol)
(force-object FfnKindSymbol)
(force-object PlanBackendSymbol)
(force-object PlanRegimeSymbol)
(force-object WeightBindingEntryType)
(force-object CompiledWeightBindingTableType)
(force-object CompiledPlanType)
(force-object NonEmptyWeightBindingsConstraint)
(force-object ModelProfileContract)
(force-object ModelProfileConfigType)
(force-object PatchAlistType)
(force-object ModelProfileScopeType)
