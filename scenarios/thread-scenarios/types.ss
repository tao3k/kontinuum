;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Types and sealed POO scope contract for `Runtime.thread-scheduler`:
;;; Unified Gerbil Scheme thread scheduling over COW KV arenas and
;;; Transformer decode batches (delegating primitives to `Runtime.concurrency`).

(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Object Bool Or Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(declare (block) (standard-bindings) (extended-bindings))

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
        ThreadScenariosFeatureContract
        thread-backend-symbol-valid?
        thread-nursery-report-valid?
        thread-decode-batch-report-valid?
        thread-rpc-report-valid?
        thread-parallel-report-valid?
        verify-thread-scenario-report!
        thread-scenarios-types-sealed?)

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

(def (thread-backend-symbol-valid? sym) => :boolean
  (if (or (eq? sym 'unified-threads) (eq? sym 'portable-threads)) #t #f))

(def (thread-nursery-report-valid? r) => :boolean
  (if (and (thread-nursery-report? r)
           (using (nr r :- thread-nursery-report)
             (and (fx>= nr.spawned 0)
                  (fx>= nr.completed 0)
                  (fx>= nr.cancelled 0)
                  (fx<= (fx+ nr.completed nr.cancelled) nr.spawned)
                  (exact-integer? nr.live-blocks-peak) (>= nr.live-blocks-peak 0)
                  (exact-integer? nr.live-blocks-after) (>= nr.live-blocks-after 0)
                  (<= nr.live-blocks-after nr.live-blocks-peak)
                  (eq? nr.zero-leak? (= nr.live-blocks-after 0)))))
    #t #f))

(def (thread-decode-batch-report-valid? r) => :boolean
  (if (and (thread-decode-batch-report? r)
           (using (dr r :- thread-decode-batch-report)
             (and (fx> dr.branches 0)
                  (fx>= dr.tokens-generated 0)
                  (boolean? dr.mask-compliant?)
                  (fx>= dr.cow-saved-blocks 0)
                  (exact-integer? dr.live-blocks-after) (>= dr.live-blocks-after 0))))
    #t #f))

(def (thread-rpc-report-valid? r) => :boolean
  (if (and (thread-rpc-report? r)
           (using (rr r :- thread-rpc-report)
             (and (fx>= rr.calls 0)
                  (fx>= rr.completed 0)
                  (fx<= rr.completed rr.calls)
                  (boolean? rr.context-preserved?)
                  (boolean? rr.unified-thread-model?))))
    #t #f))

(def (thread-parallel-report-valid? r) => :boolean
  (if (and (thread-parallel-report? r)
           (using (pr r :- thread-parallel-report)
             (and (fx>= pr.tasks 0)
                  (fx>= pr.completed 0)
                  (fx<= pr.completed pr.tasks)
                  (exact-integer? pr.sum-check)
                  (exact-integer? pr.live-blocks-after) (>= pr.live-blocks-after 0)
                  (eq? pr.zero-leak? (= pr.live-blocks-after 0)))))
    #t #f))

(def (verify-thread-scenario-report! r)
  (cond
    ((thread-nursery-report? r)
     (unless (thread-nursery-report-valid? r)
       (error "verify-thread-scenario-report!: invalid thread-nursery-report" r))
     #t)
    ((thread-decode-batch-report? r)
     (unless (thread-decode-batch-report-valid? r)
       (error "verify-thread-scenario-report!: invalid thread-decode-batch-report" r))
     #t)
    ((thread-rpc-report? r)
     (unless (thread-rpc-report-valid? r)
       (error "verify-thread-scenario-report!: invalid thread-rpc-report" r))
     #t)
    ((thread-parallel-report? r)
     (unless (thread-parallel-report-valid? r)
       (error "verify-thread-scenario-report!: invalid thread-parallel-report" r))
     #t)
    (else
     (error "verify-thread-scenario-report!: unknown report type" r))))

(define-type ThreadBackendSymbol
  (Or (Exactly 'unified-threads)
      (Exactly 'portable-threads)))

(define-type (ThreadNurseryReportType @ Type.)
  .element?: thread-nursery-report-valid?)

(define-type (ThreadDecodeBatchReportType @ Type.)
  .element?: thread-decode-batch-report-valid?)

(define-type (ThreadRpcReportType @ Type.)
  .element?: thread-rpc-report-valid?)

(define-type (ThreadParallelReportType @ Type.)
  .element?: thread-parallel-report-valid?)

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

(def %thread-scenarios-types-sealed?
  (begin
    (for-each force-object
              (list ThreadBackendSymbol
                    ThreadNurseryReportType
                    ThreadDecodeBatchReportType
                    ThreadRpcReportType
                    ThreadParallelReportType
                    ThreadSchedulerScopeType
                    ThreadScenariosFeatureContract))
    #t))

(def (thread-scenarios-types-sealed?) => :boolean
  %thread-scenarios-types-sealed?)
