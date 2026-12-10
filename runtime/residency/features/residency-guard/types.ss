;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `Record` + `Function.` Scope Contract Types for Standalone
;;; `runtime/residency-guard/` Module (`REQ-EMMU-55`, ZERO `ObjectContract.`, ZERO `Any`).

(import (only-in :clan/poo/object .cc .mix)
        (only-in :clan/poo/type define-type Type Function. Record Object Symbol String Bool)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/contracts/types StructRecordType make-feature-scope-contract)
        (only-in :tao3k/kontinuum/std/lease/types LeasePolicyRecord LeaseLedgerType)
        (only-in :tao3k/kontinuum/std/telemetry/types TelemetryCollectorRecord))

(export PlatformHeadroomPolicyRecord
        ResidencyGuardExportsType
        ResidencyGuardScopeType
        ResidencyGuardFeatureContract)

;; Composable open `Record` contract for platform headroom policies
;; extending `Std.Lease`'s `LeasePolicyRecord` via `.mix`.
(define-type PlatformHeadroomPolicyRecord
  (.cc (.mix (Record policy-id: [String]
                     platform-kind: [Symbol]
                     min-os-reserve-pct: [Integer]
                     min-os-reserve-floor-mib: [Integer]
                     max-active-primaries: [Integer]
                     max-active-aux: [Integer]
                     default-aux-cap-mib: [Integer]
                     unified-memory?: [Bool])
             LeasePolicyRecord)
       identity: 'kontinuum.residency-guard.platform-headroom-policy))

(define-type ResidencyGuardPrototypesType
  (.cc (Record base-policy: [PlatformHeadroomPolicyRecord]
               desktop-unified: [PlatformHeadroomPolicyRecord]
               server-discrete-vram: [PlatformHeadroomPolicyRecord]
               edge-constrained: [PlatformHeadroomPolicyRecord]
               memory-floor-policy: [PlatformHeadroomPolicyRecord]
               five-gib-floor: [PlatformHeadroomPolicyRecord]
               co-residency-floor: [PlatformHeadroomPolicyRecord]
               adaptive-hardware: [PlatformHeadroomPolicyRecord]
               adaptive-server: [PlatformHeadroomPolicyRecord]
               tdp-envelope: [Object]
               desktop-tdp-efficiency: [Object]
               guard: [Object]
               floor-engine: [Object])
       identity: 'kontinuum.residency-guard.prototypes
       sealed: #t))

(define-type ResidencyGuardContractsType
  (.cc (Record platform-headroom-policy: [Type]
               admission-state: [Type])
       identity: 'kontinuum.residency-guard.contracts
       sealed: #t))

(define-type ResidencyGuardExportsType
  (.cc (Record make-platform-headroom-policy: [(.cc Function. inputs: [] optional: [PlatformHeadroomPolicyRecord] outputs: [PlatformHeadroomPolicyRecord])]
               make-residency-guard-state: [(.cc Function. inputs: [Integer] optional: [PlatformHeadroomPolicyRecord] outputs: [StructRecordType])]
               make-residency-lease-ledger: [(.cc Function. inputs: [Integer] optional: [PlatformHeadroomPolicyRecord] outputs: [LeaseLedgerType])]
               make-residency-telemetry-collector: [(.cc Function. inputs: [Symbol LeaseLedgerType] outputs: [TelemetryCollectorRecord])]
               evaluate-residency-admission: [(.cc Function. inputs: [StructRecordType Symbol Integer] outputs: [StructRecordType])]
               admit-model-residency: [(.cc Function. inputs: [StructRecordType Symbol Integer] outputs: [StructRecordType])]
               release-model-residency: [(.cc Function. inputs: [StructRecordType Symbol Integer] outputs: [StructRecordType])]
               update-os-memory-pressure: [(.cc Function. inputs: [StructRecordType Symbol] outputs: [StructRecordType])]
               classify-os-pressure-from-avail-pct: [(.cc Function. inputs: [Integer] outputs: [Symbol])]
               apply-os-pressure-sample: [(.cc Function. inputs: [StructRecordType Integer] outputs: [StructRecordType])]
               select-tdp-paced-qos-tier: [(.cc Function. inputs: [Integer Integer] optional: [Object] outputs: [Symbol])]
               live-available-ram-admit?: [(.cc Function. inputs: [Integer Integer Integer Symbol] outputs: [Bool])]
               make-memory-floor-governor: [(.cc Function. inputs: [Integer] optional: [PlatformHeadroomPolicyRecord] outputs: [StructRecordType])]
               floor-governor-admit-model!: [(.cc Function. inputs: [StructRecordType StructRecordType] outputs: [StructRecordType])]
               floor-governor-release-model!: [(.cc Function. inputs: [StructRecordType Symbol] outputs: [Bool])]
               floor-governor-acquire-wave-borrow!: [(.cc Function. inputs: [StructRecordType Symbol Symbol] outputs: [Bool])]
               floor-governor-release-wave-borrow!: [(.cc Function. inputs: [StructRecordType Symbol Symbol] outputs: [Bool])]
               floor-governor-admit-allowed?: [(.cc Function. inputs: [StructRecordType] outputs: [Bool])]
               floor-governor-closed?: [(.cc Function. inputs: [StructRecordType] outputs: [Bool])]
               floor-governor-register-model-actuator!: [(.cc Function. inputs: [StructRecordType Symbol] outputs: [Bool])]
               floor-governor-request-aux-hibernate!: [(.cc Function. inputs: [StructRecordType Symbol] outputs: [Bool])]
               make-host-probed-memory-floor-governor: [(.cc Function. inputs: [] optional: [Integer Object] outputs: [Object])]
               dual-track-co-residency-feasible?: [(.cc Function. inputs: [StructRecordType StructRecordType StructRecordType] outputs: [Bool])]
               make-single-active-track-switcher: [(.cc Function. inputs: [StructRecordType] optional: [Object] outputs: [StructRecordType])]
               track-switcher-register-track!: [(.cc Function. inputs: [StructRecordType Symbol Symbol Object Object] optional: [Object Bool] outputs: [Bool])]
               track-switcher-activate!: [(.cc Function. inputs: [StructRecordType Symbol] outputs: [Object])]
               track-switcher-hibernate-active!: [(.cc Function. inputs: [StructRecordType] outputs: [Object])]
               track-switcher-telemetry: [(.cc Function. inputs: [StructRecordType] outputs: [Object])]
               adaptive-os-reserve-mib: [(.cc Function. inputs: [Integer] optional: [Bool] outputs: [Integer])]
               adaptive-gpu-working-set-cap-mib: [(.cc Function. inputs: [Integer] optional: [Bool Integer] outputs: [Integer])]
               adaptive-watermarks-mib: [(.cc Function. inputs: [Integer] optional: [Bool] outputs: [Object])]
               make-residency-circuit-breaker: [(.cc Function. inputs: [Integer] outputs: [StructRecordType])]
               make-host-probed-residency-circuit-breaker: [(.cc Function. inputs: [] optional: [Integer] outputs: [StructRecordType])]
               circuit-breaker-state: [(.cc Function. inputs: [StructRecordType] outputs: [Symbol])]
               circuit-breaker-snapshot-budget: [(.cc Function. inputs: [StructRecordType] outputs: [StructRecordType])]
               circuit-breaker-metrics: [(.cc Function. inputs: [StructRecordType] outputs: [Object])]
               prototypes: [ResidencyGuardPrototypesType]
               contracts: [ResidencyGuardContractsType])
       identity: 'kontinuum.residency-guard.exports
       sealed: #t))

;; Sealed Yuanxu DI Scope Contract for `Runtime.ResidencyGuard` (replaces `ObjectContract.`).
(define-type ResidencyGuardScopeType
  ResidencyGuardExportsType)

(def ResidencyGuardFeatureContract
  (make-feature-scope-contract
    'residency/residency-guard-feature
    'residency-guard
    'residency-guard
    'platform-adaptive-residency-and-os-headroom-guardrail
    required-export-slot: 'evaluate-residency-admission))
