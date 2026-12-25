;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +resumable-silicon-bank)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
                 DualSiliconBank?
                 DualSiliconLease?
                 ResumableWaveCheckpoint?
                 ResumableWaveRegistry?))

(export DualSiliconBankType
        DualSiliconLeaseType
        ResumableWaveCheckpointType
        ResumableWaveRegistryType
        SiliconSlotStateType
        WaveLifecycleActionType
        ResumeDecisionType
        ResumableSiliconBankExportsType
        EmmuResumableSiliconBankFeatureContract)

(define-type (DualSiliconBankType @ Type.)
  identity: 'emmu/dual-silicon-bank
  .element?: DualSiliconBank?)

(define-type (DualSiliconLeaseType @ Type.)
  identity: 'emmu/dual-silicon-lease
  .element?: DualSiliconLease?)

(define-type (ResumableWaveCheckpointType @ Type.)
  identity: 'emmu/resumable-wave-checkpoint
  .element?: ResumableWaveCheckpoint?)

(define-type (ResumableWaveRegistryType @ Type.)
  identity: 'emmu/resumable-wave-registry
  .element?: ResumableWaveRegistry?)

(define-type (SiliconSlotStateType @ Type.)
  identity: 'emmu/silicon-slot-state
  .element?: (lambda (x) (and (memq x '(empty opening active idle)) #t)))

(define-type (WaveLifecycleActionType @ Type.)
  identity: 'emmu/wave-lifecycle-action
  .element?: (lambda (x) (and (memq x '(exec-accel exec-quarantine park-pressure reject-tenant reject-capacity)) #t)))

(define-type (ResumeDecisionType @ Type.)
  identity: 'emmu/resume-decision
  .element?: (lambda (x) (and (memq x '(resume-exec-accel resume-exec-quarantine stay-parked-pressure reject-tenant reject-state reject-expired)) #t)))

(define-type ResumableSiliconBankExportsType
  (.cc (Record
         feature: [(Exactly 'resumable-silicon-bank)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/resumable-silicon-bank/interface)]
         resumable-silicon-bank-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-resumable-silicon-bank?: [(.cc Function. inputs: [] outputs: [Bool])]
         rsb-valid-tenant-domain?: [(.cc Function. inputs: [Integer] outputs: [Bool])]
         rsb-bank-conservation-ok?: [(.cc Function. inputs: [Integer Integer Integer Integer Integer Integer Integer] outputs: [Bool])]
         plan-pressure-eviction: [(.cc Function. inputs: [Integer Integer Integer Integer Integer] outputs: [List])]
         plan-wave-lifecycle: [(.cc Function. inputs: [Integer] outputs: [List])]
         plan-resume-decision: [(.cc Function. inputs: [Integer Integer Bool Integer Integer Integer] outputs: [List])]
         make-dual-silicon-bank: [(.cc Function. inputs: [] outputs: [DualSiliconBankType])]
         dual-silicon-bank-acquire!: [(.cc Function. inputs: [DualSiliconBankType Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer Integer] outputs: [DualSiliconLeaseType])]
         dual-silicon-bank-release!: [(.cc Function. inputs: [DualSiliconBankType DualSiliconLeaseType] outputs: [Bool])]
         dual-silicon-bank-evict-under-pressure!: [(.cc Function. inputs: [DualSiliconBankType Integer] outputs: [Integer])]
         dual-silicon-bank-drain!: [(.cc Function. inputs: [DualSiliconBankType] outputs: [Integer])]
         dual-silicon-bank-telemetry: [(.cc Function. inputs: [DualSiliconBankType] outputs: [List])]
         make-resumable-wave-registry: [(.cc Function. inputs: [] outputs: [ResumableWaveRegistryType])]
         park-pressure-wave!: [(.cc Function. inputs: [ResumableWaveRegistryType Integer List] outputs: [ResumableWaveCheckpointType])]
         reap-expired-checkpoints!: [(.cc Function. inputs: [ResumableWaveRegistryType] outputs: [Integer])]
         resumable-wave-registry-telemetry: [(.cc Function. inputs: [ResumableWaveRegistryType] outputs: [List])]
         execute-resident-resumable-wave!: [(.cc Function. inputs: [DualSiliconBankType ResumableWaveRegistryType Integer] outputs: [List])]
         resume-parked-silicon-wave!: [(.cc Function. inputs: [DualSiliconBankType ResumableWaveRegistryType String Integer] outputs: [List])])))

(define-type (EmmuResumableSiliconBankFeatureContract @ Type.)
  identity: 'emmu/resumable-silicon-bank-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'resumable-silicon-bank)
                    (let ((f (.ref scope 'resumable-silicon-bank)))
                      (and (object? f)
                           (.slot? f 'feature)
                           (eq? (.ref f 'feature) 'resumable-silicon-bank)
                           (.slot? f 'library)
                           (eq? (.ref f 'library) 'tao3k/kontinuum/runtime/emmu-kv/features/resumable-silicon-bank/interface)
                           (.slot? f 'resumable-silicon-bank-caps)
                           (procedure? (.ref f 'resumable-silicon-bank-caps))
                           (.slot? f 'emmu-has-resumable-silicon-bank?)
                           (procedure? (.ref f 'emmu-has-resumable-silicon-bank?))
                           (.slot? f 'rsb-valid-tenant-domain?)
                           (procedure? (.ref f 'rsb-valid-tenant-domain?))
                           (.slot? f 'rsb-bank-conservation-ok?)
                           (procedure? (.ref f 'rsb-bank-conservation-ok?))
                           (.slot? f 'plan-pressure-eviction)
                           (procedure? (.ref f 'plan-pressure-eviction))
                           (.slot? f 'plan-wave-lifecycle)
                           (procedure? (.ref f 'plan-wave-lifecycle))
                           (.slot? f 'plan-resume-decision)
                           (procedure? (.ref f 'plan-resume-decision))
                           (.slot? f 'make-dual-silicon-bank)
                           (procedure? (.ref f 'make-dual-silicon-bank))
                           (.slot? f 'dual-silicon-bank-acquire!)
                           (procedure? (.ref f 'dual-silicon-bank-acquire!))
                           (.slot? f 'dual-silicon-bank-release!)
                           (procedure? (.ref f 'dual-silicon-bank-release!))
                           (.slot? f 'dual-silicon-bank-evict-under-pressure!)
                           (procedure? (.ref f 'dual-silicon-bank-evict-under-pressure!))
                           (.slot? f 'dual-silicon-bank-drain!)
                           (procedure? (.ref f 'dual-silicon-bank-drain!))
                           (.slot? f 'dual-silicon-bank-telemetry)
                           (procedure? (.ref f 'dual-silicon-bank-telemetry))
                           (.slot? f 'make-resumable-wave-registry)
                           (procedure? (.ref f 'make-resumable-wave-registry))
                           (.slot? f 'park-pressure-wave!)
                           (procedure? (.ref f 'park-pressure-wave!))
                           (.slot? f 'reap-expired-checkpoints!)
                           (procedure? (.ref f 'reap-expired-checkpoints!))
                           (.slot? f 'resumable-wave-registry-telemetry)
                           (procedure? (.ref f 'resumable-wave-registry-telemetry))
                           (.slot? f 'execute-resident-resumable-wave!)
                           (procedure? (.ref f 'execute-resident-resumable-wave!))
                           (.slot? f 'resume-parked-silicon-wave!)
                           (procedure? (.ref f 'resume-parked-silicon-wave!)))))))
