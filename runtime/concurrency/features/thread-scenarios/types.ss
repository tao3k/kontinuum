;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Types and sealed POO scope contract for `Runtime.thread-scheduler`:
;;; Unified Gerbil Scheme thread scheduling over COW KV arenas and
;;; Transformer decode batches (delegating primitives to `Runtime.concurrency`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Object Bool Or Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export (struct-out thread-nursery-report)
        (struct-out thread-decode-batch-report)
        (struct-out thread-rpc-report)
        (struct-out thread-parallel-report)
        ThreadBackendSymbol
        ThreadNurseryReportType
        ThreadDecodeBatchReportType
        ThreadRpcReportType
        ThreadParallelReportType
        ThreadSchedulerScopeType
        ThreadScenariosFeatureContract)

(defstruct thread-nursery-report
  ((spawned          : :fixnum)
   (completed        : :fixnum)
   (cancelled        : :fixnum)
   (live-blocks-peak : :integer)
   (live-blocks-after : :integer)
   (zero-leak?       : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thread-nursery-report)

(defstruct thread-decode-batch-report
  ((branches          : :fixnum)
   (tokens-generated  : :fixnum)
   (mask-compliant?   : :boolean)
   (cow-saved-blocks  : :fixnum)
   (live-blocks-after : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thread-decode-batch-report)

(defstruct thread-rpc-report
  ((calls                 : :fixnum)
   (completed             : :fixnum)
   (context-preserved?    : :boolean)
   (unified-thread-model? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thread-rpc-report)

(defstruct thread-parallel-report
  ((tasks             : :fixnum)
   (completed         : :fixnum)
   (sum-check         : :integer)
   (live-blocks-after : :integer)
   (zero-leak?        : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thread-parallel-report)

(define-type ThreadBackendSymbol
  (Or (Exactly 'unified-threads)
      (Exactly 'portable-threads)))

(define-type (ThreadNurseryReportType @ Type.)
  .element?: thread-nursery-report?)

(define-type (ThreadDecodeBatchReportType @ Type.)
  .element?: thread-decode-batch-report?)

(define-type (ThreadRpcReportType @ Type.)
  .element?: thread-rpc-report?)

(define-type (ThreadParallelReportType @ Type.)
  .element?: thread-parallel-report?)

(define-type ThreadSchedulerScopeType
  (.cc (Record thread-backend-symbol: [(.cc Function. inputs: [] outputs: [ThreadBackendSymbol])]
               run-nursery-cow-cancellation-scenario: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [ThreadNurseryReportType])]
               run-thread-cow-decode-batch: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [ThreadDecodeBatchReportType])]
               run-thread-rpc-scenario: [(.cc Function. inputs: [] optional: [Integer] outputs: [ThreadRpcReportType])]
               run-parallel-cow-scoring: [(.cc Function. inputs: [] optional: [Integer] outputs: [ThreadParallelReportType])]
               thread-nursery-report-spawned: [(.cc Function. inputs: [ThreadNurseryReportType] outputs: [Integer])]
               thread-nursery-report-cancelled: [(.cc Function. inputs: [ThreadNurseryReportType] outputs: [Integer])]
               thread-nursery-report-live-blocks-after: [(.cc Function. inputs: [ThreadNurseryReportType] outputs: [Integer])]
               thread-nursery-report-zero-leak?: [(.cc Function. inputs: [ThreadNurseryReportType] outputs: [Bool])]
               thread-decode-batch-report-branches: [(.cc Function. inputs: [ThreadDecodeBatchReportType] outputs: [Integer])]
               thread-decode-batch-report-tokens-generated: [(.cc Function. inputs: [ThreadDecodeBatchReportType] outputs: [Integer])]
               thread-decode-batch-report-mask-compliant?: [(.cc Function. inputs: [ThreadDecodeBatchReportType] outputs: [Bool])]
               thread-decode-batch-report-cow-saved-blocks: [(.cc Function. inputs: [ThreadDecodeBatchReportType] outputs: [Integer])]
               thread-decode-batch-report-live-blocks-after: [(.cc Function. inputs: [ThreadDecodeBatchReportType] outputs: [Integer])]
               thread-rpc-report-calls: [(.cc Function. inputs: [ThreadRpcReportType] outputs: [Integer])]
               thread-rpc-report-completed: [(.cc Function. inputs: [ThreadRpcReportType] outputs: [Integer])]
               thread-rpc-report-context-preserved?: [(.cc Function. inputs: [ThreadRpcReportType] outputs: [Bool])]
               thread-rpc-report-unified-thread-model?: [(.cc Function. inputs: [ThreadRpcReportType] outputs: [Bool])]
               thread-parallel-report-tasks: [(.cc Function. inputs: [ThreadParallelReportType] outputs: [Integer])]
               thread-parallel-report-completed: [(.cc Function. inputs: [ThreadParallelReportType] outputs: [Integer])]
               thread-parallel-report-sum-check: [(.cc Function. inputs: [ThreadParallelReportType] outputs: [Integer])]
               thread-parallel-report-live-blocks-after: [(.cc Function. inputs: [ThreadParallelReportType] outputs: [Integer])]
               thread-parallel-report-zero-leak?: [(.cc Function. inputs: [ThreadParallelReportType] outputs: [Bool])]
               actor-worker-pool: [Object optional: #t])
       identity: 'thread-scheduler/scope
       sealed: #t))

(def ThreadScenariosFeatureContract
  (make-feature-scope-contract
    'concurrency/thread-scenarios-feature
    'thread-scenarios
    'thread-scenarios
    'unified-thread-cow-and-rpc-scenarios
    required-export-slot: 'thread-backend-symbol))
