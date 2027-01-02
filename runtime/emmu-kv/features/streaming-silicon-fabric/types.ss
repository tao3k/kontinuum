;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +streaming-silicon-fabric)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
                 DualSiliconBank?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric
                 StreamingSiliconSession?
                 StreamingSiliconFabricRegistry?))

(export StreamingSiliconBankHandleType
        StreamingSiliconSessionType
        StreamingSiliconFabricRegistryType
        StreamSegmentActionType
        StreamCursorStatusType
        StreamEventKindType
        StreamingSiliconFabricExportsType
        EmmuStreamingSiliconFabricFeatureContract)

(define-type (StreamingSiliconBankHandleType @ Type.)
  identity: 'emmu/streaming-silicon-bank-handle
  .element?: DualSiliconBank?)

(define-type (StreamingSiliconSessionType @ Type.)
  identity: 'emmu/streaming-silicon-session
  .element?: StreamingSiliconSession?)

(define-type (StreamingSiliconFabricRegistryType @ Type.)
  identity: 'emmu/streaming-silicon-fabric-registry
  .element?: StreamingSiliconFabricRegistry?)

(define-type (StreamSegmentActionType @ Type.)
  identity: 'emmu/stream-segment-action
  .element?: (lambda (x)
               (and (memq x '(emit-accel
                              emit-quarantine
                              park-pressure
                              complete
                              reject-tenant
                              reject-cursor
                              reject-state
                              reject-expired
                              reject-capacity))
                    #t)))

(define-type (StreamCursorStatusType @ Type.)
  identity: 'emmu/stream-cursor-status
  .element?: (lambda (x) (and (memq x '(ok done replay ahead invalid)) #t)))

(define-type (StreamEventKindType @ Type.)
  identity: 'emmu/stream-event-kind
  .element?: (lambda (x)
               (and (memq x '(token-chunk
                              pressure-parked
                              quarantine-rollback
                              wave-complete))
                    #t)))

(define-type StreamingSiliconFabricExportsType
  (.cc (Record
         feature: [(Exactly 'streaming-silicon-fabric)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/streaming-silicon-fabric/interface)]
         streaming-silicon-fabric-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-streaming-silicon-fabric?: [(.cc Function. inputs: [] outputs: [Bool])]
         estimate-dual-substrate-slot-bytes: [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer Integer Integer] outputs: [Integer])]
         plan-streaming-segment-start: [(.cc Function. inputs: [Integer] outputs: [List])]
         plan-streaming-segment-resume: [(.cc Function. inputs: [Integer Integer Bool Integer Integer Integer Integer Integer Integer Integer] outputs: [List])]
         make-streaming-silicon-fabric-registry: [(.cc Function. inputs: [] outputs: [StreamingSiliconFabricRegistryType])]
         encode-streaming-fabric-sse-frame: [(.cc Function. inputs: [StreamEventKindType Integer List] outputs: [String])]
         start-streaming-silicon-wave!: [(.cc Function. inputs: [StreamingSiliconBankHandleType StreamingSiliconFabricRegistryType Integer] outputs: [String])]
         resume-streaming-silicon-wave!: [(.cc Function. inputs: [StreamingSiliconBankHandleType StreamingSiliconFabricRegistryType String Integer Integer] outputs: [String])]
         reap-streaming-silicon-sessions!: [(.cc Function. inputs: [StreamingSiliconFabricRegistryType] outputs: [Integer])]
         streaming-silicon-fabric-telemetry: [(.cc Function. inputs: [StreamingSiliconFabricRegistryType] outputs: [List])])))

(define-type (EmmuStreamingSiliconFabricFeatureContract @ Type.)
  identity: 'emmu/streaming-silicon-fabric-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'streaming-silicon-fabric)
                    (let ((f (.ref scope 'streaming-silicon-fabric)))
                      (and (object? f)
                           (.slot? f 'feature)
                           (eq? (.ref f 'feature) 'streaming-silicon-fabric)
                           (.slot? f 'library)
                           (eq? (.ref f 'library) 'tao3k/kontinuum/runtime/emmu-kv/features/streaming-silicon-fabric/interface)
                           (.slot? f 'streaming-silicon-fabric-caps)
                           (procedure? (.ref f 'streaming-silicon-fabric-caps))
                           (.slot? f 'emmu-has-streaming-silicon-fabric?)
                           (procedure? (.ref f 'emmu-has-streaming-silicon-fabric?))
                           (.slot? f 'estimate-dual-substrate-slot-bytes)
                           (procedure? (.ref f 'estimate-dual-substrate-slot-bytes))
                           (.slot? f 'plan-streaming-segment-start)
                           (procedure? (.ref f 'plan-streaming-segment-start))
                           (.slot? f 'plan-streaming-segment-resume)
                           (procedure? (.ref f 'plan-streaming-segment-resume))
                           (.slot? f 'make-streaming-silicon-fabric-registry)
                           (procedure? (.ref f 'make-streaming-silicon-fabric-registry))
                           (.slot? f 'encode-streaming-fabric-sse-frame)
                           (procedure? (.ref f 'encode-streaming-fabric-sse-frame))
                           (.slot? f 'start-streaming-silicon-wave!)
                           (procedure? (.ref f 'start-streaming-silicon-wave!))
                           (.slot? f 'resume-streaming-silicon-wave!)
                           (procedure? (.ref f 'resume-streaming-silicon-wave!))
                           (.slot? f 'reap-streaming-silicon-sessions!)
                           (procedure? (.ref f 'reap-streaming-silicon-sessions!))
                           (.slot? f 'streaming-silicon-fabric-telemetry)
                           (procedure? (.ref f 'streaming-silicon-fabric-telemetry)))))))
