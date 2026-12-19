;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +graceful-drain-checkpoint)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
                 DualSiliconBank?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
                 DurableCheckpointStore?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
                 GracefulHandoffTicket?
                 GracefulDrainCoordinator?))

(export GracefulDrainBankHandleType
        GracefulDrainStoreHandleType
        GracefulHandoffTicketType
        GracefulDrainCoordinatorType
        DrainLifecycleStateType
        WriterLockStatusType
        HandoffAdmissionStatusType
        GracefulDrainCheckpointExportsType
        EmmuGracefulDrainCheckpointFeatureContract)

(define-type (GracefulDrainBankHandleType @ Type.)
  identity: 'emmu/graceful-drain-bank-handle
  .element?: DualSiliconBank?)

(define-type (GracefulDrainStoreHandleType @ Type.)
  identity: 'emmu/graceful-drain-store-handle
  .element?: DurableCheckpointStore?)

(define-type (GracefulHandoffTicketType @ Type.)
  identity: 'emmu/graceful-handoff-ticket
  .element?: GracefulHandoffTicket?)

(define-type (GracefulDrainCoordinatorType @ Type.)
  identity: 'emmu/graceful-drain-coordinator
  .element?: GracefulDrainCoordinator?)

(define-type (DrainLifecycleStateType @ Type.)
  identity: 'emmu/drain-lifecycle-state
  .element?: (lambda (x)
               (and (memq x '(active draining sealed stopped)) #t)))

(define-type (WriterLockStatusType @ Type.)
  identity: 'emmu/writer-lock-status
  .element?: (lambda (x)
               (and (memq x '(acquired contended invalid-path io-error stale-epoch)) #t)))

(define-type (HandoffAdmissionStatusType @ Type.)
  identity: 'emmu/handoff-admission-status
  .element?: (lambda (x)
               (and (memq x '(ok
                              seal-mismatch
                              stale-epoch
                              state-not-sealed
                              unsealed-sessions
                              leaked-handles
                              dir-mismatch
                              invalid))
                    #t)))

(define-type GracefulDrainCheckpointExportsType
  (.cc (Record
         feature: [(Exactly 'graceful-drain-checkpoint)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/graceful-drain-checkpoint/interface)]
         graceful-drain-checkpoint-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-graceful-drain-checkpoint?: [(.cc Function. inputs: [] outputs: [Bool])]
         acquire-graceful-drain-coordinator!: [(.cc Function. inputs: [String] outputs: [Bool Integer GracefulDrainCoordinatorType])]
         release-graceful-drain-coordinator!: [(.cc Function. inputs: [GracefulDrainCoordinatorType] outputs: [Bool])]
         graceful-drain-admit-request!: [(.cc Function. inputs: [GracefulDrainCoordinatorType Bool] outputs: [Bool Integer List])]
         graceful-drain-leave-request!: [(.cc Function. inputs: [GracefulDrainCoordinatorType] outputs: [Integer])]
         graceful-drain-allow-fenced-write?: [(.cc Function. inputs: [GracefulDrainCoordinatorType] outputs: [Bool])]
         begin-graceful-drain-and-seal!: [(.cc Function. inputs: [GracefulDrainCoordinatorType GracefulDrainStoreHandleType GracefulDrainBankHandleType] outputs: [Bool Integer List])]
         accept-graceful-handoff!: [(.cc Function. inputs: [GracefulDrainCoordinatorType GracefulDrainStoreHandleType GracefulHandoffTicketType] outputs: [Bool Integer List])]
         graceful-drain-telemetry: [(.cc Function. inputs: [GracefulDrainCoordinatorType] outputs: [List])])))

(define-type (EmmuGracefulDrainCheckpointFeatureContract @ Type.)
  identity: 'emmu/graceful-drain-checkpoint-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'graceful-drain-checkpoint)
         (let ((exports (.ref x 'graceful-drain-checkpoint)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature library
                         graceful-drain-checkpoint-caps
                         emmu-has-graceful-drain-checkpoint?
                         acquire-graceful-drain-coordinator!
                         release-graceful-drain-coordinator!
                         graceful-drain-admit-request!
                         graceful-drain-leave-request!
                         graceful-drain-allow-fenced-write?
                         begin-graceful-drain-and-seal!
                         accept-graceful-handoff!
                         graceful-drain-telemetry))
                (eq? (.ref exports 'feature) 'graceful-drain-checkpoint)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/emmu-kv/features/graceful-drain-checkpoint/interface)
                (procedure? (.ref exports 'graceful-drain-checkpoint-caps))
                (procedure? (.ref exports 'emmu-has-graceful-drain-checkpoint?))
                (procedure? (.ref exports 'acquire-graceful-drain-coordinator!))
                (procedure? (.ref exports 'release-graceful-drain-coordinator!))
                (procedure? (.ref exports 'graceful-drain-admit-request!))
                (procedure? (.ref exports 'graceful-drain-leave-request!))
                (procedure? (.ref exports 'graceful-drain-allow-fenced-write?))
                (procedure? (.ref exports 'begin-graceful-drain-and-seal!))
                (procedure? (.ref exports 'accept-graceful-handoff!))
                (procedure? (.ref exports 'graceful-drain-telemetry)))))))
