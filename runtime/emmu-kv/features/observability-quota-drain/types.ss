;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +observability-quota-drain)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
                 DualSiliconBank?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
                 DurableCheckpointStore?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
                 GracefulDrainCoordinator?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
                 TenantQuotaUsage?
                 ObservabilityQuotaController?))

(export ObservabilityBankHandleType
        ObservabilityStoreHandleType
        ObservabilityDrainCoordinatorType
        TenantQuotaUsageType
        ObservabilityQuotaControllerType
        SignalStopStateType
        ProbeReadinessStatusType
        QuotaAdmissionStatusType
        ObservabilityQuotaDrainExportsType
        EmmuObservabilityQuotaDrainFeatureContract)

(define-type (ObservabilityBankHandleType @ Type.)
  identity: 'emmu/observability-bank-handle
  .element?: DualSiliconBank?)

(define-type (ObservabilityStoreHandleType @ Type.)
  identity: 'emmu/observability-store-handle
  .element?: DurableCheckpointStore?)

(define-type (ObservabilityDrainCoordinatorType @ Type.)
  identity: 'emmu/observability-drain-coordinator
  .element?: GracefulDrainCoordinator?)

(define-type (TenantQuotaUsageType @ Type.)
  identity: 'emmu/tenant-quota-usage
  .element?: TenantQuotaUsage?)

(define-type (ObservabilityQuotaControllerType @ Type.)
  identity: 'emmu/observability-quota-controller
  .element?: ObservabilityQuotaController?)

(define-type (SignalStopStateType @ Type.)
  identity: 'emmu/signal-stop-state
  .element?: (lambda (x)
               (and (memq x '(armed sigterm sigint)) #t)))

(define-type (ProbeReadinessStatusType @ Type.)
  identity: 'emmu/probe-readiness-status
  .element?: (lambda (x)
               (and (memq x '(ready
                              not-ready-signal
                              not-ready-draining
                              not-ready-unlocked
                              not-ready-degraded))
                    #t)))

(define-type (QuotaAdmissionStatusType @ Type.)
  identity: 'emmu/quota-admission-status
  .element?: (lambda (x)
               (and (memq x '(admit
                              reject-tenant
                              reject-draining
                              reject-sessions
                              reject-bytes
                              reject-tokens
                              reject-invalid))
                    #t)))

(define-type ObservabilityQuotaDrainExportsType
  (.cc (Record
         feature: [(Exactly 'observability-quota-drain)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/observability-quota-drain/interface)]
         observability-quota-drain-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-observability-quota-drain?: [(.cc Function. inputs: [] outputs: [Bool])]
         make-observability-quota-controller: [(.cc Function. inputs: [] outputs: [ObservabilityQuotaControllerType])]
         configure-tenant-quota-limits!: [(.cc Function. inputs: [ObservabilityQuotaControllerType Integer Integer Integer] outputs: [Bool])]
         install-emmu-signal-handlers!: [(.cc Function. inputs: [] outputs: [Bool])]
         restore-emmu-signal-handlers!: [(.cc Function. inputs: [] outputs: [Bool])]
         poll-emmu-signal-state: [(.cc Function. inputs: [] outputs: [SignalStopStateType])]
         emmu-signal-count: [(.cc Function. inputs: [] outputs: [Integer])]
         reset-emmu-signal-latch!: [(.cc Function. inputs: [] outputs: [Bool])]
         raise-emmu-self-signal!: [(.cc Function. inputs: [SignalStopStateType] outputs: [Bool])]
         evaluate-emmu-probes: [(.cc Function. inputs: [ObservabilityQuotaControllerType ObservabilityDrainCoordinatorType ObservabilityBankHandleType] outputs: [List])]
         admit-tenant-silicon-quota!: [(.cc Function. inputs: [ObservabilityQuotaControllerType ObservabilityDrainCoordinatorType Integer Integer Integer Integer] outputs: [Bool Integer List])]
         release-tenant-silicon-quota!: [(.cc Function. inputs: [ObservabilityQuotaControllerType Integer Integer Integer Integer] outputs: [List])]
         trigger-signal-auto-drain!: [(.cc Function. inputs: [ObservabilityQuotaControllerType ObservabilityDrainCoordinatorType ObservabilityStoreHandleType ObservabilityBankHandleType] outputs: [Bool Integer List])]
         render-emmu-prometheus-metrics: [(.cc Function. inputs: [ObservabilityQuotaControllerType ObservabilityDrainCoordinatorType ObservabilityStoreHandleType ObservabilityBankHandleType] outputs: [String])]
         observability-quota-telemetry: [(.cc Function. inputs: [ObservabilityQuotaControllerType ObservabilityDrainCoordinatorType ObservabilityBankHandleType] outputs: [List])])))

(define-type (EmmuObservabilityQuotaDrainFeatureContract @ Type.)
  identity: 'emmu/observability-quota-drain-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'observability-quota-drain)
         (let ((exports (.ref x 'observability-quota-drain)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature library
                         observability-quota-drain-caps
                         emmu-has-observability-quota-drain?
                         make-observability-quota-controller
                         configure-tenant-quota-limits!
                         install-emmu-signal-handlers!
                         restore-emmu-signal-handlers!
                         poll-emmu-signal-state
                         emmu-signal-count
                         reset-emmu-signal-latch!
                         raise-emmu-self-signal!
                         evaluate-emmu-probes
                         admit-tenant-silicon-quota!
                         release-tenant-silicon-quota!
                         trigger-signal-auto-drain!
                         render-emmu-prometheus-metrics
                         observability-quota-telemetry))
                (eq? (.ref exports 'feature) 'observability-quota-drain)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/emmu-kv/features/observability-quota-drain/interface)
                (procedure? (.ref exports 'observability-quota-drain-caps))
                (procedure? (.ref exports 'emmu-has-observability-quota-drain?))
                (procedure? (.ref exports 'make-observability-quota-controller))
                (procedure? (.ref exports 'configure-tenant-quota-limits!))
                (procedure? (.ref exports 'install-emmu-signal-handlers!))
                (procedure? (.ref exports 'restore-emmu-signal-handlers!))
                (procedure? (.ref exports 'poll-emmu-signal-state))
                (procedure? (.ref exports 'emmu-signal-count))
                (procedure? (.ref exports 'reset-emmu-signal-latch!))
                (procedure? (.ref exports 'raise-emmu-self-signal!))
                (procedure? (.ref exports 'evaluate-emmu-probes))
                (procedure? (.ref exports 'admit-tenant-silicon-quota!))
                (procedure? (.ref exports 'release-tenant-silicon-quota!))
                (procedure? (.ref exports 'trigger-signal-auto-drain!))
                (procedure? (.ref exports 'render-emmu-prometheus-metrics))
                (procedure? (.ref exports 'observability-quota-telemetry)))))))
