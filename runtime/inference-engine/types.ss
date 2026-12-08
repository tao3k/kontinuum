;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record String List Any)
        (only-in :clan/poo/number Integer)
        (only-in "../recurrent-state/objects.ss" KVPoolType)
        "./objects.ss"
        "./model-objects.ss"
        "./execution-engine.ss"
        "./bpe-tokenizer.ss")
(export BranchSpecList
        AgentSpecList
        BranchScoreFn
        TreeSearchReportType
        DeepTreeReportType
        AgentLifecycleReportType
        ModelInstanceType
        ExecutionEngineType
        BatchContextType
        DecodeContextType
        BpeTokenizerType
        InferenceEngineScopeType)

(define-type (BranchSpecList @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap pair? v))))

(define-type (AgentSpecList @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap list? v))))

(define-type (BranchScoreFn @ Type.)
  .element?: procedure?)

(define-type (TreeSearchReportType @ Type.)
  .element?: tree-search-report?)

(define-type (DeepTreeReportType @ Type.)
  .element?: deep-tree-report?)

(define-type (AgentLifecycleReportType @ Type.)
  .element?: agent-lifecycle-report?)

(define-type (ModelInstanceType @ Type.)
  .element?: model-instance?)

(define-type (ExecutionEngineType @ Type.)
  .element?: engine-instance?)

(define-type (BatchContextType @ Type.)
  .element?: batch-context?)

(define-type (DecodeContextType @ Type.)
  .element?: decode-context?)

(define-type (BpeTokenizerType @ Type.)
  .element?: bpe-tokenizer?)

(define-type InferenceEngineScopeType
  (.cc (Record run-continuation-tree-search:
               [(.cc Function. inputs: [KVPoolType (List String) BranchSpecList BranchScoreFn]
                     optional: [Integer]
                     outputs: [TreeSearchReportType])]
               run-deep-continuation-tree:
               [(.cc Function. inputs: [KVPoolType Integer Integer Integer]
                     outputs: [DeepTreeReportType])]
               run-agent-suspend-lifecycle:
               [(.cc Function. inputs: [KVPoolType AgentSpecList]
                     outputs: [AgentLifecycleReportType])]
               model-create:
               [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer Integer Integer]
                     outputs: [Any])]
               engine-create:
               [(.cc Function. inputs: [String ModelInstanceType Any Integer Integer]
                     outputs: [Any])]
               batch-ctx-create:
               [(.cc Function. inputs: [ModelInstanceType Integer Integer]
                     outputs: [Any])]
               tok-load:
               [(.cc Function. inputs: [String]
                     outputs: [Any])]
               tok-create-synthetic-bpe:
               [(.cc Function. inputs: []
                     outputs: [BpeTokenizerType])])
       identity: 'inference-engine/scope
       sealed: #t))
