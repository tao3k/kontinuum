;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .mix)
        (only-in :clan/poo/type define-type Type. Function. Record Object String Bool List OrFalse)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/types EngineProtocolContract StructRecordType)
        (only-in :tao3k/kontinuum/runtime/recurrent-state/objects KVPoolType)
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
        ArenaHandleType
        ExecutionEngineProtoRecord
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

(define-type ArenaHandleType
  StructRecordType)

;; Composable `Record` + `.mix` contract satisfied by every POO execution engine prototype.
(define-type ExecutionEngineProtoRecord
  (.cc (.mix (Record backend-name: [String]
                     device-name: [String]
                     supports-async-pipeline: [Integer]
                     zero-copy-arena: [Integer])
             EngineProtocolContract)
       identity: 'inference-engine/engine-proto-record))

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
                     outputs: [(OrFalse ModelInstanceType)])]
               engine-create:
               [(.cc Function. inputs: [String ModelInstanceType ArenaHandleType Integer Integer]
                     outputs: [(OrFalse ExecutionEngineType)])]
               engine-destroyed?:
               [(.cc Function. inputs: [ExecutionEngineType]
                     outputs: [Bool])]
               engine-plans-created:
               [(.cc Function. inputs: [ExecutionEngineType]
                     outputs: [Integer])]
               engine-plans-reclaimed:
               [(.cc Function. inputs: [ExecutionEngineType]
                     outputs: [Integer])]
               engine-retired-pinned-plans:
               [(.cc Function. inputs: [ExecutionEngineType]
                     outputs: [Integer])]
               engine-inflight-slots:
               [(.cc Function. inputs: [ExecutionEngineType]
                     outputs: [Integer])]
               batch-ctx-create:
               [(.cc Function. inputs: [ModelInstanceType Integer Integer]
                     outputs: [(OrFalse BatchContextType)])]
               tok-load:
               [(.cc Function. inputs: [String]
                     outputs: [(OrFalse BpeTokenizerType)])]
               tok-create-synthetic-bpe:
               [(.cc Function. inputs: []
                     outputs: [BpeTokenizerType])]
               execution-policy:
               [Object optional: #t]
               execution-residency:
               [Object optional: #t]
               engine-state-index:
               [Object optional: #t]
               cuda:
               [Object optional: #t])
       identity: 'inference-engine/scope
       sealed: #t))
