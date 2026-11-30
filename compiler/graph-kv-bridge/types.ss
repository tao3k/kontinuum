;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool String Symbol List)
        (only-in :clan/poo/number Integer)
        "./objects.ss")

(export SharedOrgEpochCoordinatorType
        ConsultationSignalsType
        DistilledFrontierPacketType
        TtlEscalationCoalescerType
        GraphKvCustodyManagerType
        OpaqueValueType
        BridgeAlistType
        CasClaimVectorType
        GraphKvBridgeScopeType)

(define-type (SharedOrgEpochCoordinatorType @ Type.)
  .element?: shared-org-epoch-coordinator?)

(define-type (ConsultationSignalsType @ Type.)
  .element?: consultation-signals?)

(define-type (DistilledFrontierPacketType @ Type.)
  .element?: distilled-frontier-packet?)

(define-type (TtlEscalationCoalescerType @ Type.)
  .element?: ttl-escalation-coalescer?)

(define-type (GraphKvCustodyManagerType @ Type.)
  .element?: graph-kv-custody-manager?)

(define-type (OpaqueValueType @ Type.)
  .element?: (lambda (_v) #t))

(define-type (BridgeAlistType @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap pair? v))))

(define-type (CasClaimVectorType @ Type.)
  .element?: (lambda (v) (and (vector? v) (= (vector-length v) 3))))

(define-type GraphKvBridgeScopeType
  (.cc (Record
        compute-optimal-epoch-period:
          [(.cc Function. inputs: [Integer Integer Integer] optional: [Integer] outputs: [Integer])]
        create-shared-org-epoch-coordinator:
          [(.cc Function. inputs: [] optional: [OpaqueValueType String] outputs: [SharedOrgEpochCoordinatorType])]
        coordinator-current-epoch:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType] outputs: [Integer])]
        coordinator-stats:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType] outputs: [BridgeAlistType])]
        epoch-ingest-marlin-dispatch!:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType OpaqueValueType] optional: [Bool] outputs: [BridgeAlistType])]
        epoch-register-task!:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType OpaqueValueType] outputs: [Integer])]
        peer-cas-claim-task!:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType OpaqueValueType OpaqueValueType Integer] outputs: [CasClaimVectorType])]
        peer-commit-task-done!:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType OpaqueValueType OpaqueValueType Integer] outputs: [Bool])]
        epoch-compact-backbone!:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType String] outputs: [BridgeAlistType])]
        marlin-receipt->consultation-signals:
          [(.cc Function. inputs: [OpaqueValueType] optional: [Symbol Bool Bool OpaqueValueType (List OpaqueValueType)] outputs: [ConsultationSignalsType])]
        select-consultation-action:
          [(.cc Function. inputs: [ConsultationSignalsType] outputs: [Symbol])]
        build-distilled-frontier-packet:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType OpaqueValueType Symbol] optional: [(List OpaqueValueType) Integer (List OpaqueValueType)] outputs: [DistilledFrontierPacketType])]
        apply-frontier-feedback-writeback!:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType Integer OpaqueValueType Symbol OpaqueValueType OpaqueValueType] optional: [Bool Symbol] outputs: [Symbol])]
        peer-read-shared-feedback:
          [(.cc Function. inputs: [SharedOrgEpochCoordinatorType] outputs: [BridgeAlistType])]
        keepalive-beats-cold-write?:
          [(.cc Function. inputs: [Integer Integer Integer Integer Integer] outputs: [Bool])]
        create-ttl-escalation-coalescer:
          [(.cc Function. inputs: [] optional: [Integer Integer Integer Integer] outputs: [TtlEscalationCoalescerType])]
        ttl-coalescer-enqueue-or-flush!:
          [(.cc Function. inputs: [TtlEscalationCoalescerType OpaqueValueType OpaqueValueType Integer] optional: [Bool] outputs: [BridgeAlistType])]
        ttl-coalescer-keepalive-tick!:
          [(.cc Function. inputs: [TtlEscalationCoalescerType Integer Integer Integer Integer Integer] outputs: [BridgeAlistType])]
        ttl-coalescer-stats:
          [(.cc Function. inputs: [TtlEscalationCoalescerType] outputs: [BridgeAlistType])]
        create-graph-kv-custody-manager:
          [(.cc Function. inputs: [] optional: [Integer] outputs: [GraphKvCustodyManagerType])]
        kv-custody-register-backbone!:
          [(.cc Function. inputs: [GraphKvCustodyManagerType OpaqueValueType (List String)] optional: [(List OpaqueValueType) String] outputs: [Integer])]
        kv-custody-fork-session!:
          [(.cc Function. inputs: [GraphKvCustodyManagerType OpaqueValueType OpaqueValueType] optional: [(List String) (List OpaqueValueType)] outputs: [Integer])]
        kv-custody-detach-session!:
          [(.cc Function. inputs: [GraphKvCustodyManagerType OpaqueValueType] outputs: [Integer])]
        kv-custody-submit-gpu-ticket!:
          [(.cc Function. inputs: [GraphKvCustodyManagerType OpaqueValueType] outputs: [Integer])]
        kv-custody-retire-gpu-ticket!:
          [(.cc Function. inputs: [GraphKvCustodyManagerType OpaqueValueType] outputs: [BridgeAlistType])]
        kv-custody-ingest-marlin-reconcile!:
          [(.cc Function. inputs: [GraphKvCustodyManagerType OpaqueValueType] optional: [(List OpaqueValueType)] outputs: [BridgeAlistType])]
        kv-custody-touch-live!:
          [(.cc Function. inputs: [GraphKvCustodyManagerType OpaqueValueType] outputs: [Bool])]
        kv-custody-session-live?:
          [(.cc Function. inputs: [GraphKvCustodyManagerType OpaqueValueType] outputs: [Bool])]
        kv-custody-session-reclaimed?:
          [(.cc Function. inputs: [GraphKvCustodyManagerType OpaqueValueType] outputs: [Bool])]
        kv-custody-stats:
          [(.cc Function. inputs: [GraphKvCustodyManagerType] outputs: [BridgeAlistType])]
        kv-custody-destroy!:
          [(.cc Function. inputs: [GraphKvCustodyManagerType] outputs: [Integer])]
        benchmark-lever-b-c11-vs-lru:
          [(.cc Function. inputs: [] optional: [Integer Integer Integer Integer Integer] outputs: [BridgeAlistType])])
       identity: 'graph-kv-bridge/scope
       sealed: #t))
