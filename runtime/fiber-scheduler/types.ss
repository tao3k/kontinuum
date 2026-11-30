;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly)
        (only-in :clan/poo/number Integer))
(export (struct-out fiber-nursery-report)
        (struct-out fiber-decode-batch-report)
        (struct-out fiber-actor-rpc-report)
        FiberBackendSymbol
        FiberNurseryReportType
        FiberDecodeBatchReportType
        FiberActorRpcReportType
        FiberSchedulerScopeType)

(defstruct fiber-nursery-report
  ((spawned          : :fixnum)
   (completed        : :fixnum)
   (cancelled        : :fixnum)
   (live-blocks-peak : :integer)
   (live-blocks-after : :integer)
   (zero-leak?       : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#fiber-nursery-report)

(defstruct fiber-decode-batch-report
  ((branches          : :fixnum)
   (tokens-generated  : :fixnum)
   (mask-compliant?   : :boolean)
   (cow-saved-blocks  : :fixnum)
   (live-blocks-after : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#fiber-decode-batch-report)

(defstruct fiber-actor-rpc-report
  ((calls              : :fixnum)
   (completed          : :fixnum)
   (context-preserved? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#fiber-actor-rpc-report)

(define-type FiberBackendSymbol
  (Or (Exactly 'smp-unified-threads)
      (Exactly 'smp-work-stealing)
      (Exactly 'cooperative-portable)))

(define-type (FiberNurseryReportType @ Type.)
  .element?: fiber-nursery-report?)

(define-type (FiberDecodeBatchReportType @ Type.)
  .element?: fiber-decode-batch-report?)

(define-type (FiberActorRpcReportType @ Type.)
  .element?: fiber-actor-rpc-report?)

(define-type FiberSchedulerScopeType
  (.cc (Record fiber-backend-symbol: [(.cc Function. inputs: [] outputs: [FiberBackendSymbol])]
               run-nursery-cow-cancellation-scenario: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [FiberNurseryReportType])]
               run-fiber-cow-decode-batch: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [FiberDecodeBatchReportType])]
               run-fiber-actor-tool-rpc: [(.cc Function. inputs: [] optional: [Integer] outputs: [FiberActorRpcReportType])]
               fiber-nursery-report-spawned: [(.cc Function. inputs: [FiberNurseryReportType] outputs: [Integer])]
               fiber-nursery-report-cancelled: [(.cc Function. inputs: [FiberNurseryReportType] outputs: [Integer])]
               fiber-nursery-report-live-blocks-after: [(.cc Function. inputs: [FiberNurseryReportType] outputs: [Integer])]
               fiber-nursery-report-zero-leak?: [(.cc Function. inputs: [FiberNurseryReportType] outputs: [Bool])]
               fiber-decode-batch-report-branches: [(.cc Function. inputs: [FiberDecodeBatchReportType] outputs: [Integer])]
               fiber-decode-batch-report-tokens-generated: [(.cc Function. inputs: [FiberDecodeBatchReportType] outputs: [Integer])]
               fiber-decode-batch-report-mask-compliant?: [(.cc Function. inputs: [FiberDecodeBatchReportType] outputs: [Bool])]
               fiber-decode-batch-report-cow-saved-blocks: [(.cc Function. inputs: [FiberDecodeBatchReportType] outputs: [Integer])]
               fiber-decode-batch-report-live-blocks-after: [(.cc Function. inputs: [FiberDecodeBatchReportType] outputs: [Integer])]
               fiber-actor-rpc-report-calls: [(.cc Function. inputs: [FiberActorRpcReportType] outputs: [Integer])]
               fiber-actor-rpc-report-completed: [(.cc Function. inputs: [FiberActorRpcReportType] outputs: [Integer])]
               fiber-actor-rpc-report-context-preserved?: [(.cc Function. inputs: [FiberActorRpcReportType] outputs: [Bool])])
       identity: 'fiber-scheduler/scope
       sealed: #t))
