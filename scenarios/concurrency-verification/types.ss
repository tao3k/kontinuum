;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Types and sealed POO scope contract for `Scenarios.concurrency-verification`:
;;; High-concurrency Gerbil `:std/actor` (`ActorNursery`, `actor-call`,
;;; `actor-call-async`, `completion-try-abandon!`), `:std/control`, and
;;; `:std/sync/atomic` verification scenarios coupled with C11 COW arenas.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly)
        (only-in :clan/poo/number Integer))
(export (struct-out actor-nursery-report)
        (struct-out control-atomic-report)
        (struct-out barrier-precheck-report)
        BarrierPrecheckVerdict
        ActorNurseryReportType
        ControlAtomicReportType
        BarrierPrecheckReportType
        ConcurrencyVerificationScopeType)

(defstruct actor-nursery-report
  ((actors-spawned       : :fixnum)
   (sync-rpcs-completed  : :fixnum)
   (async-rpcs-completed : :fixnum)
   (timed-out-abandoned  : :fixnum)
   (context-preserved?   : :boolean)
   (zero-orphans?        : :boolean)
   (live-blocks-after    : :integer)
   (zero-leak?           : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#actor-nursery-report)

(defstruct control-atomic-report
  ((contenders                  : :fixnum)
   (oneshot-winners             : :fixnum)
   (oneshot-rejected            : :fixnum)
   (consumed-promotion-blocked? : :boolean)
   (barrier-blocked-capture?    : :boolean)
   (multishot-cow-branches      : :fixnum)
   (tail-effects-executed       : :fixnum)
   (live-blocks-after           : :integer)
   (zero-leak?                  : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#control-atomic-report)

(defstruct barrier-precheck-report
  ((barrier-raised?      : :boolean)
   (consumed-after-fail? : :boolean)
   (verdict              : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#barrier-precheck-report)

(define-type BarrierPrecheckVerdict
  (Or (Exactly 'preserves-live)
      (Exactly 'burned-before-barrier-check)
      (Exactly 'portable-skip)))

(define-type (ActorNurseryReportType @ Type.)
  .element?: actor-nursery-report?)

(define-type (ControlAtomicReportType @ Type.)
  .element?: control-atomic-report?)

(define-type (BarrierPrecheckReportType @ Type.)
  .element?: barrier-precheck-report?)

(define-type ConcurrencyVerificationScopeType
  (.cc (Record run-actor-nursery-cow-storm: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [ActorNurseryReportType])]
               run-control-atomic-stress: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [ControlAtomicReportType])]
               probe-oneshot-barrier-precheck: [(.cc Function. inputs: [] outputs: [BarrierPrecheckReportType])]
               actor-nursery-report-actors-spawned: [(.cc Function. inputs: [ActorNurseryReportType] outputs: [Integer])]
               actor-nursery-report-sync-rpcs-completed: [(.cc Function. inputs: [ActorNurseryReportType] outputs: [Integer])]
               actor-nursery-report-async-rpcs-completed: [(.cc Function. inputs: [ActorNurseryReportType] outputs: [Integer])]
               actor-nursery-report-timed-out-abandoned: [(.cc Function. inputs: [ActorNurseryReportType] outputs: [Integer])]
               actor-nursery-report-context-preserved?: [(.cc Function. inputs: [ActorNurseryReportType] outputs: [Bool])]
               actor-nursery-report-zero-orphans?: [(.cc Function. inputs: [ActorNurseryReportType] outputs: [Bool])]
               actor-nursery-report-zero-leak?: [(.cc Function. inputs: [ActorNurseryReportType] outputs: [Bool])]
               control-atomic-report-oneshot-winners: [(.cc Function. inputs: [ControlAtomicReportType] outputs: [Integer])]
               control-atomic-report-oneshot-rejected: [(.cc Function. inputs: [ControlAtomicReportType] outputs: [Integer])]
               control-atomic-report-consumed-promotion-blocked?: [(.cc Function. inputs: [ControlAtomicReportType] outputs: [Bool])]
               control-atomic-report-barrier-blocked-capture?: [(.cc Function. inputs: [ControlAtomicReportType] outputs: [Bool])]
               control-atomic-report-multishot-cow-branches: [(.cc Function. inputs: [ControlAtomicReportType] outputs: [Integer])]
               control-atomic-report-tail-effects-executed: [(.cc Function. inputs: [ControlAtomicReportType] outputs: [Integer])]
               control-atomic-report-zero-leak?: [(.cc Function. inputs: [ControlAtomicReportType] outputs: [Bool])]
               barrier-precheck-report-verdict: [(.cc Function. inputs: [BarrierPrecheckReportType] outputs: [BarrierPrecheckVerdict])])
       identity: 'concurrency-verification/scope
       sealed: #t))
