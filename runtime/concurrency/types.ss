;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Types and sealed POO scope contract for `Runtime.concurrency`:
;;; Unified Gerbil Scheme thread, nursery, atomic, and delimited control
;;; substrate (`:std/sync/nursery`, `:std/sync/atomic`, `:std/control`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Object Bool Or Exactly List)
        (only-in :clan/poo/number Integer))
(export ThreadRuntimeSymbol
        ControlRuntimeSymbol
        OneShotCellStateSymbol
        ConcurrencyProcedureType
        ConcurrencyAnyType
        ConcurrencyScopeType)

(define-type ThreadRuntimeSymbol
  (Or (Exactly 'unified-threads)
      (Exactly 'portable-threads)))

(define-type ControlRuntimeSymbol
  (Or (Exactly 'native-control)
      (Exactly 'portable-control)))

(define-type OneShotCellStateSymbol
  (Or (Exactly 'live)
      (Exactly 'consumed)
      (Exactly 'multishot)))

(define-type (ConcurrencyProcedureType @ Type.)
  .element?: procedure?)

(define-type (ConcurrencyAnyType @ Type.)
  .element?: (lambda (_v) #t))

(define-type ConcurrencyScopeType
  (.cc (Record thread-runtime-kind: [(.cc Function. inputs: [] outputs: [ThreadRuntimeSymbol])]
               control-runtime-kind: [(.cc Function. inputs: [] outputs: [ControlRuntimeSymbol])]
               with-thread-nursery: [(.cc Function. inputs: [ConcurrencyProcedureType] outputs: [ConcurrencyAnyType])]
               spawn-in-nursery: [(.cc Function. inputs: [ConcurrencyAnyType ConcurrencyProcedureType] outputs: [ConcurrencyAnyType])]
               cancel-nursery!: [(.cc Function. inputs: [ConcurrencyAnyType] outputs: [ConcurrencyAnyType])]
               nursery-is-cancelled?: [(.cc Function. inputs: [ConcurrencyAnyType] outputs: [Bool])]
               parallel-range: [(.cc Function. inputs: [Integer Integer ConcurrencyProcedureType] outputs: [ConcurrencyAnyType])]
               parallel-map-list: [(.cc Function. inputs: [ConcurrencyProcedureType (List ConcurrencyAnyType)] outputs: [(List ConcurrencyAnyType)])]
               make-fx-counter: [(.cc Function. inputs: [Integer] outputs: [ConcurrencyAnyType])]
               fx-counter-ref: [(.cc Function. inputs: [ConcurrencyAnyType] outputs: [Integer])]
               fx-counter-set!: [(.cc Function. inputs: [ConcurrencyAnyType Integer] outputs: [ConcurrencyAnyType])]
               fx-counter-cas!: [(.cc Function. inputs: [ConcurrencyAnyType Integer Integer] outputs: [Integer])]
               fx-counter-add!: [(.cc Function. inputs: [ConcurrencyAnyType Integer] outputs: [Integer])]
               fx-counter-max!: [(.cc Function. inputs: [ConcurrencyAnyType Integer] outputs: [ConcurrencyAnyType])]
               make-oneshot-cell: [(.cc Function. inputs: [] outputs: [ConcurrencyAnyType])]
               oneshot-cell-state: [(.cc Function. inputs: [ConcurrencyAnyType] outputs: [OneShotCellStateSymbol])]
               oneshot-cell-claim!: [(.cc Function. inputs: [ConcurrencyAnyType] outputs: [Bool])]
               oneshot-cell-promote!: [(.cc Function. inputs: [ConcurrencyAnyType] outputs: [Bool])]
               call-with-control-barrier: [(.cc Function. inputs: [ConcurrencyProcedureType] outputs: [ConcurrencyAnyType])]
               actor-coordination: [Object optional: #t]
               adaptive-actor-plan: [Object optional: #t]
               actor-dispatch-pool: [Object optional: #t]
               adaptive-actor-supervisor: [Object optional: #t]
               actor-worker-pool: [Object optional: #t]
               worker-io-lane: [Object optional: #t]
               fiber-continuation-lane: [Object optional: #t]
               actor-executor: [Object optional: #t]
               event-latch: [Object optional: #t]
               topic-directory: [Object optional: #t]
               spec-egress-broker: [Object optional: #t]
               quant-dispatch: [Object optional: #t])
       identity: 'concurrency/scope
       sealed: #t))
