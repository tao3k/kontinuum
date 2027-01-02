;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Pipelines` Domain Interfaces, Sealed `Record`
;;; Algebraic Contracts & Scope Types (`std/pipelines/types.ss`, ZERO `Any`).
;;;
;;; Formal Feature Name:        'composable-serving-stage-pipeline-domain
;;; Formal Implementation Name: 'interface-vtable-and-clos-lifecycle-stage-pipeline

(import :std/interface
        (only-in :clan/poo/object .cc .mix)
        (only-in :clan/poo/type define-type Type. Record Function. Object Symbol Bool List Or OrFalse)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/telemetry/types)

(export
  PipelineStageIface
  PipelineStageIface?
  is-PipelineStageIface?
  PipelineStageIface-stage-name
  PipelineStageIface-stage-admissible?
  PipelineStageIface-stage-run

  (struct-out pipeline-outcome)
  PipelineOutcomeType
  PipelineStageIfaceType
  PipelineStageElementType
  PipelineGuardFnType
  PipelineStepFnType
  PipelineStageRecord
  StdPipelinesScopeType)

;; Native Gerbil `:std/interface` O(1) vtable for typed pipeline stage records.
(interface PipelineStageIface
  (stage-name) => :symbol
  (stage-admissible? ctx) => :boolean
  (stage-run ctx))

;; Sealed immutable result returned by `run-pipeline-stages`.
(defstruct pipeline-outcome
  ((status           :- :symbol)   ;; 'completed | 'short-circuited | 'rejected
   (terminal-stage   :- :symbol)
   value
   (short-circuited? :- :boolean)
   (visited-stages   :- :list))
  final: #t
  transparent: #t)

(define-type (PipelineOutcomeType @ Type.)
  identity: 'std/pipeline-outcome
  .element?: pipeline-outcome?)

(define-type (PipelineStageIfaceType @ Type.)
  identity: 'std/pipeline-stage-iface
  .element?: (lambda (x) (or (PipelineStageIface? x) (is-PipelineStageIface? x))))

(define-type PipelineGuardFnType
  (.cc Function. inputs: [ProtocolContextType] outputs: [Bool]))

;; Composable `Record` contract satisfied by every POO pipeline stage prototype.
(define-type PipelineStageRecord
  (.cc (.mix (Record stage-name: [Symbol]
                     can-short-circuit?: [Bool]
                     step-fn: [(.cc Function. inputs: [Object ProtocolContextType]
                                    outputs: [LifecycleResultType])])
             EngineProtocolContract)
       identity: 'std/pipeline-stage-record))

(define-type PipelineStageElementType
  (Or PipelineStageRecord PipelineStageIfaceType))

(define-type PipelineStepFnType
  (.cc Function. inputs: [PipelineStageElementType ProtocolContextType]
       outputs: [LifecycleResultType]))

;; Sealed `Record` + `Function.` Yuanxu Scope Contract for `Std.Pipelines`.
(define-type StdPipelinesScopeType
  (.cc (Record prototypes:
               [(.cc (Record stage-base: [PipelineStageRecord]
                             guard-stage-mixin: [PipelineStageRecord]
                             short-circuit-stage-mixin: [PipelineStageRecord]
                             observability-stage-mixin: [PipelineStageRecord])
                     sealed: #t)]
               generics:
               [(.cc (Record pipeline-stage-names: [(.cc Function. inputs: [PipelineStageRecord] outputs: [(List Symbol)])]
                             pipeline-stage-admissible?: [(.cc Function. inputs: [PipelineStageRecord ProtocolContextType] outputs: [Bool])]
                             stage-dispatch: [(.cc Function. inputs: [PipelineStageRecord EngineProtocolContract ProtocolContextType] outputs: [LifecycleResultType])])
                     sealed: #t)]
               runner:
               [(.cc (Record run-stages: [(.cc Function. inputs: [(List PipelineStageElementType) ProtocolContextType]
                                               optional: [EngineProtocolContract (OrFalse TelemetrySinkType)]
                                               outputs: [PipelineOutcomeType])]
                             make-typed-stage: [(.cc Function. inputs: [Symbol PipelineGuardFnType PipelineStepFnType]
                                                     outputs: [PipelineStageIfaceType])])
                     sealed: #t)])
       identity: 'std/pipelines-scope
       sealed: #t))
