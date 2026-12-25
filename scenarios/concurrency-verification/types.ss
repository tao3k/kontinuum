;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Types and sealed POO scope contract for `Scenarios.concurrency-verification`:
;;; High-concurrency Gerbil `:std/actor` (`ActorNursery`, `actor-call`,
;;; `actor-call-async`, `completion-try-abandon!`), `:std/control`, and
;;; `:std/sync/atomic` verification scenarios coupled with C11 COW arenas.

(import (only-in :clan/poo/object .cc object? force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly)
        (only-in :clan/poo/number Integer))
(export (struct-out actor-nursery-report)
        (struct-out control-atomic-report)
        (struct-out barrier-precheck-report)
        barrier-precheck-verdict-valid?
        actor-nursery-report-valid?
        control-atomic-report-valid?
        barrier-precheck-report-valid?
        verify-concurrency-verification-report!
        concurrency-verification-types-sealed?
        BarrierPrecheckVerdict
        ActorNurseryReportType
        ControlAtomicReportType
        BarrierPrecheckReportType
        ConcurrencyVerificationScopeType)

(declare (block) (standard-bindings) (extended-bindings))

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

;; Load-time immutable O(1) `eq?` LUT for barrier precheck verdicts.
(def +barrier-precheck-verdicts+
  (let ((ht (make-hash-table-eq size: 8)))
    (hash-put! ht 'preserves-live #t)
    (hash-put! ht 'burned-before-barrier-check #t)
    (hash-put! ht 'portable-skip #t)
    ht))

(def (barrier-precheck-verdict-valid? v) => :boolean
  (if (and (symbol? v) (hash-key? +barrier-precheck-verdicts+ v)) #t #f))

;; O(1) fail-closed structural invariant validators bound directly to POO types.
(def (actor-nursery-report-valid? r) => :boolean
  (if (actor-nursery-report? r)
    (let ((sp   (actor-nursery-report-actors-spawned r))
          (sr   (actor-nursery-report-sync-rpcs-completed r))
          (ar   (actor-nursery-report-async-rpcs-completed r))
          (ta   (actor-nursery-report-timed-out-abandoned r))
          (live (actor-nursery-report-live-blocks-after r))
          (zl?  (actor-nursery-report-zero-leak? r)))
      (and (fixnum? sp) (fx>= sp 0)
           (fixnum? sr) (fx>= sr 0)
           (fixnum? ar) (fx>= ar 0)
           (fixnum? ta) (fx>= ta 0)
           (boolean? (actor-nursery-report-context-preserved? r))
           (boolean? (actor-nursery-report-zero-orphans? r))
           (integer? live) (>= live 0)
           (boolean? zl?)
           (eq? zl? (= live 0))))
    #f))

(def (control-atomic-report-valid? r) => :boolean
  (if (control-atomic-report? r)
    (let ((c    (control-atomic-report-contenders r))
          (w    (control-atomic-report-oneshot-winners r))
          (rej  (control-atomic-report-oneshot-rejected r))
          (mb   (control-atomic-report-multishot-cow-branches r))
          (te   (control-atomic-report-tail-effects-executed r))
          (live (control-atomic-report-live-blocks-after r))
          (zl?  (control-atomic-report-zero-leak? r)))
      (and (fixnum? c) (fx>= c 0)
           (fixnum? w) (fx>= w 0) (fx<= w 1)
           (fixnum? rej) (fx>= rej 0)
           (fx= (fx+ w rej) c)
           (boolean? (control-atomic-report-consumed-promotion-blocked? r))
           (boolean? (control-atomic-report-barrier-blocked-capture? r))
           (fixnum? mb) (fx>= mb 0)
           (fixnum? te) (fx>= te 0)
           (integer? live) (>= live 0)
           (boolean? zl?)
           (eq? zl? (= live 0))))
    #f))

(def (barrier-precheck-report-valid? r) => :boolean
  (if (barrier-precheck-report? r)
    (let ((br? (barrier-precheck-report-barrier-raised? r))
          (cf? (barrier-precheck-report-consumed-after-fail? r))
          (v   (barrier-precheck-report-verdict r)))
      (and (boolean? br?)
           (boolean? cf?)
           (barrier-precheck-verdict-valid? v)
           (cond
             ((eq? v 'preserves-live) (and br? (not cf?)))
             ((eq? v 'burned-before-barrier-check) (and br? cf?))
             (else #t))))
    #f))

(def (verify-concurrency-verification-report! r)
  (cond
    ((actor-nursery-report-valid? r) #t)
    ((control-atomic-report-valid? r) #t)
    ((barrier-precheck-report-valid? r) #t)
    (else (error "invalid concurrency verification report" r))))

(define-type BarrierPrecheckVerdict
  (Or (Exactly 'preserves-live)
      (Exactly 'burned-before-barrier-check)
      (Exactly 'portable-skip)))

(define-type (ActorNurseryReportType @ Type.)
  .element?: actor-nursery-report-valid?)

(define-type (ControlAtomicReportType @ Type.)
  .element?: control-atomic-report-valid?)

(define-type (BarrierPrecheckReportType @ Type.)
  .element?: barrier-precheck-report-valid?)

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

(for-each force-object
          (list BarrierPrecheckVerdict
                ActorNurseryReportType
                ControlAtomicReportType
                BarrierPrecheckReportType
                ConcurrencyVerificationScopeType))

(def (concurrency-verification-types-sealed?) => :boolean
  (if (and (object? BarrierPrecheckVerdict)
           (object? ActorNurseryReportType)
           (object? ControlAtomicReportType)
           (object? BarrierPrecheckReportType)
           (object? ConcurrencyVerificationScopeType)
           (barrier-precheck-verdict-valid? 'preserves-live))
    #t
    #f))
