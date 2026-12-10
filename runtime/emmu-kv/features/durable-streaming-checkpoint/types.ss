;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +durable-streaming-checkpoint)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
                 DualSiliconBank?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
                 DurableCheckpointRecord?
                 DurableCheckpointStore?))

(export DurableSiliconBankHandleType
        DurableCheckpointRecordType
        DurableCheckpointStoreType
        CheckpointSlotOriginType
        CheckpointRecoveryStatusType
        CheckpointRotationActionType
        DurableStreamingCheckpointExportsType
        EmmuDurableStreamingCheckpointFeatureContract)

(define-type (DurableSiliconBankHandleType @ Type.)
  identity: 'emmu/durable-silicon-bank-handle
  .element?: DualSiliconBank?)

(define-type (DurableCheckpointRecordType @ Type.)
  identity: 'emmu/durable-checkpoint-record
  .element?: DurableCheckpointRecord?)

(define-type (DurableCheckpointStoreType @ Type.)
  identity: 'emmu/durable-checkpoint-store
  .element?: DurableCheckpointStore?)

(define-type (CheckpointSlotOriginType @ Type.)
  identity: 'emmu/checkpoint-slot-origin
  .element?: (lambda (x) (and (memq x '(none primary previous)) #t)))

(define-type (CheckpointRecoveryStatusType @ Type.)
  identity: 'emmu/checkpoint-recovery-status
  .element?: (lambda (x)
               (and (memq x '(ok
                              tenant-denied
                              expired
                              geometry-mismatch
                              both-rejected
                              cursor-conflict))
                    #t)))

(define-type (CheckpointRotationActionType @ Type.)
  identity: 'emmu/checkpoint-rotation-action
  .element?: (lambda (x)
               (and (memq x '(skip-absent
                              promote
                              skip-poisoned
                              reject-regress))
                    #t)))

(define-type DurableStreamingCheckpointExportsType
  (.cc (Record
         feature: [(Exactly 'durable-streaming-checkpoint)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/durable-streaming-checkpoint/interface)]
         durable-streaming-checkpoint-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-durable-streaming-checkpoint?: [(.cc Function. inputs: [] outputs: [Bool])]
         compute-dsc-geometry-digest: [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer Integer] outputs: [Integer])]
         compute-dsc-session-key-hash: [(.cc Function. inputs: [String] outputs: [Integer])]
         seal-durable-checkpoint-record: [(.cc Function. inputs: [DurableCheckpointRecordType] outputs: [String])]
         make-durable-checkpoint-store: [(.cc Function. inputs: [String] outputs: [DurableCheckpointStoreType])]
         persist-durable-checkpoint!: [(.cc Function. inputs: [DurableCheckpointStoreType DurableCheckpointRecordType List List] outputs: [List])]
         recover-durable-checkpoint!: [(.cc Function. inputs: [DurableCheckpointStoreType String Integer Integer Integer] outputs: [List])]
         start-durable-streaming-wave!: [(.cc Function. inputs: [DurableCheckpointStoreType DurableSiliconBankHandleType Integer] outputs: [List])]
         resume-durable-streaming-wave!: [(.cc Function. inputs: [DurableCheckpointStoreType DurableSiliconBankHandleType String Integer Integer] outputs: [List])]
         rehydrate-durable-checkpoint-dir!: [(.cc Function. inputs: [DurableCheckpointStoreType Integer Integer] outputs: [List])]
         durable-checkpoint-store-telemetry: [(.cc Function. inputs: [DurableCheckpointStoreType] outputs: [List])])))

(define-type (EmmuDurableStreamingCheckpointFeatureContract @ Type.)
  identity: 'emmu/durable-streaming-checkpoint-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'durable-streaming-checkpoint)
                    (let ((f (.ref scope 'durable-streaming-checkpoint)))
                      (and (object? f)
                           (.slot? f 'feature)
                           (eq? (.ref f 'feature) 'durable-streaming-checkpoint)
                           (.slot? f 'library)
                           (eq? (.ref f 'library) 'tao3k/kontinuum/runtime/emmu-kv/features/durable-streaming-checkpoint/interface)
                           (.slot? f 'durable-streaming-checkpoint-caps)
                           (procedure? (.ref f 'durable-streaming-checkpoint-caps))
                           (.slot? f 'emmu-has-durable-streaming-checkpoint?)
                           (procedure? (.ref f 'emmu-has-durable-streaming-checkpoint?))
                           (.slot? f 'compute-dsc-geometry-digest)
                           (procedure? (.ref f 'compute-dsc-geometry-digest))
                           (.slot? f 'compute-dsc-session-key-hash)
                           (procedure? (.ref f 'compute-dsc-session-key-hash))
                           (.slot? f 'seal-durable-checkpoint-record)
                           (procedure? (.ref f 'seal-durable-checkpoint-record))
                           (.slot? f 'make-durable-checkpoint-store)
                           (procedure? (.ref f 'make-durable-checkpoint-store))
                           (.slot? f 'persist-durable-checkpoint!)
                           (procedure? (.ref f 'persist-durable-checkpoint!))
                           (.slot? f 'recover-durable-checkpoint!)
                           (procedure? (.ref f 'recover-durable-checkpoint!))
                           (.slot? f 'start-durable-streaming-wave!)
                           (procedure? (.ref f 'start-durable-streaming-wave!))
                           (.slot? f 'resume-durable-streaming-wave!)
                           (procedure? (.ref f 'resume-durable-streaming-wave!))
                           (.slot? f 'rehydrate-durable-checkpoint-dir!)
                           (procedure? (.ref f 'rehydrate-durable-checkpoint-dir!))
                           (.slot? f 'durable-checkpoint-store-telemetry)
                           (procedure? (.ref f 'durable-checkpoint-store-telemetry)))))))
