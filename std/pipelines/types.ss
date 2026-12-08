;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Pipelines` Domain Interfaces, Sealed `Record`
;;; Contracts & Scope Types (`std/pipelines/types.ss`).
;;;
;;; Formal Feature Name:        'composable-serving-stage-pipeline-domain
;;; Formal Implementation Name: 'interface-vtable-and-clos-lifecycle-stage-pipeline

(import :std/interface
        (only-in :clan/poo/object .cc .mix)
        (only-in :clan/poo/type define-type Type. Record Function. Object Symbol Bool Any List)
        "../contracts/types.ss")

(export
  PipelineStageIface
  PipelineStageIface?
  is-PipelineStageIface?
  PipelineStageIface-stage-name
  PipelineStageIface-stage-admissible?
  PipelineStageIface-stage-run

  (struct-out pipeline-outcome)
  PipelineOutcomeType
  PipelineStageRecord
  StdPipelinesScopeType)

;; Native Gerbil `:std/interface` O(1) vtable for typed pipeline stage records.
(interface PipelineStageIface
  (stage-name) => :symbol
  (stage-admissible? (ctx : :t)) => :boolean
  (stage-run (ctx : :t)))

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

;; Composable `Record` contract satisfied by every POO pipeline stage prototype.
(define-type PipelineStageRecord
  (.cc (.mix (Record stage-name: [Symbol]
                     can-short-circuit?: [Bool]
                     step-fn: [(.cc Function. inputs: [Any Any] outputs: [Any])])
             EngineProtocolContract)
       identity: 'std/pipeline-stage-record))

;; Sealed `Record` + `Function.` Yuanxu Scope Contract for `Std.Pipelines`.
(define-type StdPipelinesScopeType
  (.cc (Record prototypes:
               [(.cc (Record stage-base: [PipelineStageRecord]
                             guard-stage-mixin: [PipelineStageRecord]
                             short-circuit-stage-mixin: [PipelineStageRecord]
                             observability-stage-mixin: [PipelineStageRecord])
                     sealed: #t)]
               generics:
               [(.cc (Record pipeline-stage-names: [(.cc Function. inputs: [Object] outputs: [(List Symbol)])]
                             pipeline-stage-admissible?: [(.cc Function. inputs: [Object Any] outputs: [Bool])]
                             stage-dispatch: [(.cc Function. inputs: [Object Object Any] outputs: [LifecycleResultType])])
                     sealed: #t)]
               runner:
               [(.cc (Record run-stages: [AnyFunctionType]
                             make-typed-stage: [(.cc Function. inputs: [Symbol AnyFunctionType AnyFunctionType] outputs: [Any])])
                     sealed: #t)])
       identity: 'std/pipelines-scope
       sealed: #t))
