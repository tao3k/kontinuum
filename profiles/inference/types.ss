;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Strictly Typed Gerbil-POO Contracts for `Profiles.inference`
;;; (ZERO `Any` / `:t` types, ZERO legacy `ObjectContract.`). Every profile axis
;;; is a declarative POO Config constrained by a native `:clan/poo/type` `Record`
;;; plus refinement `Type.` and lowered to POO-lowered AOT.

(import (only-in :clan/poo/object .cc .o .@ object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol String Object List element?)
        (only-in :clan/poo/number Integer)
        "runtime-core.ss"
        "kernel-profile.ss"
        "spec-profile.ss")

(export SlotSpecList
        ProfileCatalogObject
        CompiledRuntimeProfileType
        StagedKernelSpecType
        KernelProfileDescType
        SpeculationPolicyDescType
        ModelRuntimeConfigContract
        ModelRuntimeConfigType
        HardwareProfileContract
        HardwareProfileConfigType
        KernelDispatchProfileContract
        KernelDispatchProfileConfigType
        KernelProfileContract
        KernelProfileConfigType
        SpeculationProfileContract
        SpeculationProfileConfigType
        DtypeCapabilityContract
        DtypeCapabilityType
        TargetKernelMatrixContract
        TargetKernelMatrixType
        ServingProfileContract
        ServingProfileConfigType
        ConcurrencyProfileContract
        ConcurrencyProfileConfigType
        MemoryEnvelopeContract
        MemoryEnvelopeConfigType
        GovernanceFloorContract
        GovernanceFloorConfigType
        ProfileBundleContract
        ProfileBundleConfigType
        InferenceProfilesScopeType)

(define-type (SlotSpecList @ Type.)
  .element?: list?)

(define-type (ProfileCatalogObject @ Type.)
  .element?: (lambda (v) (not (not v))))

(define-type (CompiledRuntimeProfileType @ Type.)
  .element?: compiled-runtime-profile?)

(define-type (KernelDispatchRuleType @ Type.)
  .element?: kernel-dispatch-rule?)

(define-type (StagedKernelSpecType @ Type.)
  .element?: staged-kernel-spec?)

(define-type (KernelProfileDescType @ Type.)
  .element?: kernel-profile-desc?)

(define-type (SpeculationPolicyDescType @ Type.)
  .element?: spec-policy-desc?)

(define-type (SpeculationSafetyConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (let ((mw (.@ v max-w))
                          (mn (.@ v min-ngram))
                          (mx (.@ v max-ngram))
                          (sl (.@ v ssm-stride-low))
                          (sh (.@ v ssm-stride-high))
                          (st (.@ v ssm-stride-thresh))
                          (cg (.@ v cohort-gate-pct))
                          (mvr (.@ v max-verify-rows)))
                      (and (>= mw 1) (<= mw +spec-alloc-max-w+)
                           (>= mn 2) (<= mn mx) (<= mx +spec-alloc-max-ngram+)
                           (>= sl 1) (>= sh sl) (>= st 1)
                           (>= cg 0) (<= cg 100)
                           (>= mvr 16) (<= mvr 1024))))))

(define-type StateKindSym
  (Or (Exactly 'paged-kv) (Exactly 'mla-latent) (Exactly 'ssm-snapshot)))
(define-type BackendSym
  (Or (Exactly 'apple-metal) (Exactly 'cuda) (Exactly 'portable-cpu)))
(define-type WeightMemModeSym
  (Or (Exactly 'mmap-q2t) (Exactly 'mmap-raw) (Exactly 'resident)))
(define-type KvDtypeSym
  (Or (Exactly 'q8_0) (Exactly 'f16) (Exactly 'f32)))
(define-type PrefixPublishSym
  (Or (Exactly 'block-aligned) (Exactly 'exact-boundary)))
(define-type Tier3ModeSym
  (Or (Exactly 'kslab-only) (Exactly 'kslab-plus-kssm)))

(define-type SpeculationProfileRecord
  (.cc (Record profile-id: [Symbol]
               max-w: [Integer]
               max-ngram: [Integer]
               min-ngram: [Integer]
               hash-probes: [Integer]
               own-scans: [Integer]
               ssm-stride-low: [Integer]
               ssm-stride-high: [Integer]
               ssm-stride-thresh: [Integer]
               ssm-ring-max-mib: [Integer]
               cohort-gate-pct: [Integer]
               allow-hetero-hijack?: [Bool]
               max-verify-rows: [Integer]
               fair-share-concurrent?: [Bool])
       identity: 'kontinuum.speculation-profile-config.record))

(define-type (SpeculationProfileContract @ Type.)
  identity: 'kontinuum.speculation-profile-config
  .element?: (lambda (x)
               (and (element? SpeculationProfileRecord x)
                    (element? SpeculationSafetyConstraint x))))

(define-type (SpeculationProfileConfigType @ Type.)
  .element?: (lambda (x) (element? SpeculationProfileContract x)))

;; Phase-2 Kernel Capability Matrix Contracts (zero silent dtype omission,
;; contiguous slot indexing, SRAM ceiling & Audit0ULP non-downgrade).
(define-type (DtypeCapabilityBoundsConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (>= (.@ v ext-slot) 0)
                    (>= (.@ v block-elems) 1)
                    (> (.@ v max-sram-bytes) 0)
                    (string? (.@ v msl-name))
                    (> (string-length (.@ v msl-name)) 0)
                    ;; Audit0ULP baseline MUST always be certified for every frontier dtype.
                    (.@ v audit-0ulp?))))

(define-type DtypeCapabilityRecord
  (.cc (Record dtype-sym: [Symbol]
               c-enum: [Symbol]
               ext-slot: [Integer]
               msl-name: [String]
               block-elems: [Integer]
               tiled-amx?: [Bool]
               fused-swiglu?: [Bool]
               fused-multi?: [Bool]
               fast-b1-gemv?: [Bool]
               fast-b1-swiglu?: [Bool]
               fast-b1-multi?: [Bool]
               audit-0ulp?: [Bool]
               max-sram-bytes: [Integer])
       identity: 'kontinuum.dtype-capability.record))

(define-type (DtypeCapabilityContract @ Type.)
  identity: 'kontinuum.dtype-capability
  .element?: (lambda (x)
               (and (element? DtypeCapabilityRecord x)
                    (element? DtypeCapabilityBoundsConstraint x))))

(define-type (DtypeCapabilityType @ Type.)
  .element?: (lambda (x) (element? DtypeCapabilityContract x)))

(define-type (KernelMatrixCompletenessConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (let* ((rows (.@ v dtype-rows))
                           (req-d (.@ v required-dtypes))
                           (sram-cap (.@ v max-sram-bytes))
                           (full-fast? (.@ v require-full-fast-b1?))
                           (full-fused? (.@ v require-full-fusion?)))
                      (and (list? rows)
                           (pair? rows)
                           (list? req-d)
                           (> sram-cap 0)
                           ;; Every row satisfies DtypeCapabilityContract and target SRAM ceiling.
                           (andmap (lambda (r)
                                     (and (element? DtypeCapabilityContract r)
                                          (<= (.@ r max-sram-bytes) sram-cap)
                                          (.@ r audit-0ulp?)
                                          (or (not full-fast?)
                                              (and (.@ r fast-b1-gemv?)
                                                   (.@ r fast-b1-swiglu?)
                                                   (.@ r fast-b1-multi?)))
                                          (or (not full-fused?)
                                              (and (.@ r tiled-amx?)
                                                   (.@ r fused-swiglu?)
                                                   (.@ r fused-multi?)))))
                                   rows)
                           ;; Contiguous unique ext-slot indices 0 .. N-1 (zero slot gaps/collisions).
                           (let ((n (length rows)))
                             (let lp ((i 0))
                               (or (>= i n)
                                   (and (= (length (filter (lambda (r) (= (.@ r ext-slot) i)) rows)) 1)
                                        (lp (+ i 1))))))
                           ;; Every required dtype MUST be explicitly covered (zero silent omission!).
                           (andmap (lambda (d)
                                     (pair? (filter (lambda (r) (eq? (.@ r dtype-sym) d)) rows)))
                                   req-d))))))

(define-type TargetKernelMatrixRecord
  (.cc (Record profile-id: [Symbol]
               backend: [BackendSym]
               silicon-target: [Symbol]
               max-sram-bytes: [Integer]
               require-full-fast-b1?: [Bool]
               require-full-fusion?: [Bool]
               required-dtypes: [(List Symbol)]
               dtype-rows: [(List DtypeCapabilityType)])
       identity: 'kontinuum.target-kernel-matrix.record))

(define-type (TargetKernelMatrixContract @ Type.)
  identity: 'kontinuum.target-kernel-matrix
  .element?: (lambda (x)
               (and (element? TargetKernelMatrixRecord x)
                    (element? KernelMatrixCompletenessConstraint x))))

(define-type (TargetKernelMatrixType @ Type.)
  .element?: (lambda (x) (element? TargetKernelMatrixContract x)))

(define-type (ModelRuntimeGeometryConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (> (.@ v n-layers) 0)
                    (> (.@ v kv-block-bytes) 0)
                    (>= (.@ v ssm-slot-bytes) 0)
                    (>= (.@ v default-spec-window) 0)
                    (>= (.@ v default-prefill-chunk) 32))))

(define-type ModelRuntimeConfigRecord
  (.cc (Record profile-id: [Symbol]
               family: [Symbol]
               state-kind: [StateKindSym]
               decoupled-ssm?: [Bool]
               ssm-slot-bytes: [Integer]
               kv-block-bytes: [Integer]
               n-layers: [Integer]
               weight-dtype: [Symbol]
               prefix-publish-policy: [PrefixPublishSym]
               tier3-cartridge-mode: [Tier3ModeSym]
               default-spec-window: [Integer]
               default-prefill-chunk: [Integer])
       identity: 'kontinuum.model-runtime-config.record))

(define-type (ModelRuntimeConfigContract @ Type.)
  identity: 'kontinuum.model-runtime-config
  .element?: (lambda (x)
               (and (element? ModelRuntimeConfigRecord x)
                    (element? ModelRuntimeGeometryConstraint x))))

(define-type (HardwareBoundsConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (> (.@ v max-sram-bytes) 0)
                    (> (.@ v ram-mib) 0)
                    (>= (.@ v host-workers) 1))))

(define-type HardwareProfileRecord
  (.cc (Record profile-id: [Symbol]
               backend: [BackendSym]
               silicon-target: [Symbol]
               max-sram-bytes: [Integer]
               ram-mib: [Integer]
               ssm-pool-mib: [Integer]
               ssm-ring-max-mib: [Integer]
               tier3-disk-mib: [Integer]
               host-workers: [Integer])
       identity: 'kontinuum.hardware-profile-config.record))

(define-type (HardwareProfileContract @ Type.)
  identity: 'kontinuum.hardware-profile-config
  .element?: (lambda (x)
               (and (element? HardwareProfileRecord x)
                    (element? HardwareBoundsConstraint x))))

(define-type (KernelDispatchNonEmptyConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v) (pair? (.@ v dispatch-rules)))))

(define-type KernelDispatchProfileRecord
  (.cc (Record profile-id: [Symbol]
               silicon-target: [Symbol]
               dispatch-rules: [(List KernelDispatchRuleType)])
       identity: 'kontinuum.kernel-dispatch-profile-config.record))

(define-type (KernelDispatchProfileContract @ Type.)
  identity: 'kontinuum.kernel-dispatch-profile-config
  .element?: (lambda (x)
               (and (element? KernelDispatchProfileRecord x)
                    (element? KernelDispatchNonEmptyConstraint x))))

(define-type (KernelProfileBoundsConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (> (.@ v max-sram-bytes) 0)
                    (pair? (.@ v dispatch-rules)))))

(define-type KernelProfileRecord
  (.cc (Record profile-id: [Symbol]
               backend: [BackendSym]
               silicon-target: [Symbol]
               state-kind: [Symbol]
               weight-dtype: [Symbol]
               dispatch-rules: [(List KernelDispatchRuleType)]
               staged-specs: [(List StagedKernelSpecType)]
               require-audit-0ulp?: [Bool]
               max-sram-bytes: [Integer])
       identity: 'kontinuum.kernel-profile-config.record))

(define-type (KernelProfileContract @ Type.)
  identity: 'kontinuum.kernel-profile-config
  .element?: (lambda (x)
               (and (element? KernelProfileRecord x)
                    (element? KernelProfileBoundsConstraint x))))

(define-type (ServingBoundsConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (>= (.@ v spec-window) 0)
                    (>= (.@ v prefill-chunk-tokens) 32)
                    (>= (.@ v ssm-ring-max-mib) 0)
                    (>= (.@ v reserved-active-ssm-slots) 0))))

(define-type ServingProfileRecord
  (.cc (Record profile-id: [Symbol]
               weight-mem-mode: [WeightMemModeSym]
               kv-dtype: [KvDtypeSym]
               ssm-state-dtype: [KvDtypeSym]
               spec-window: [Integer]
               prefill-chunk-tokens: [Integer]
               tier3-enabled?: [Bool]
               ssm-ring-max-mib: [Integer]
               reserved-active-ssm-slots: [Integer]
               require-poo-contract?: [Bool]
               require-audit-0ulp?: [Bool]
               require-formal-proof?: [Bool])
       identity: 'kontinuum.serving-profile-config.record))

(define-type (ServingProfileContract @ Type.)
  identity: 'kontinuum.serving-profile-config
  .element?: (lambda (x)
               (and (element? ServingProfileRecord x)
                    (element? ServingBoundsConstraint x))))

(define-type (GovernanceFloorConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (boolean? (.@ v require-poo-contract?)))))

(define-type GovernanceFloorRecord
  (.cc (Record require-poo-contract?: [Bool]
               require-audit-0ulp?: [Bool]
               require-formal-proof?: [Bool])
       identity: 'kontinuum.governance-floor-config.record))

(define-type (GovernanceFloorContract @ Type.)
  identity: 'kontinuum.governance-floor-config
  .element?: (lambda (x)
               (and (element? GovernanceFloorRecord x)
                    (element? GovernanceFloorConstraint x))))

(define-type (ConcurrencyBoundsConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (>= (.@ v pool-workers) 1)
                    (<= (.@ v pool-workers) 32)
                    (>= (.@ v pool-scratch-cap) 16)
                    (<= (.@ v pool-scratch-cap) 4096)
                    (>= (.@ v io-prefetch-lanes) 0)
                    (<= (.@ v io-prefetch-lanes) 4)
                    (>= (.@ v cont-vm-quanta-per-tick) 1)
                    (<= (.@ v cont-vm-quanta-per-tick) 16))))

(define-type ConcurrencyProfileRecord
  (.cc (Record profile-id: [Symbol]
               pool-workers: [Integer]
               pool-scratch-cap: [Integer]
               min-batch-tokenize: [Integer]
               min-batch-c4-compile: [Integer]
               min-batch-cold-dfa: [Integer]
               min-batch-warm-dfa: [Integer]
               min-batch-sample: [Integer]
               min-batch-spec-verify: [Integer]
               kv-slice-slabs: [Integer]
               io-prefetch-lanes: [Integer]
               cont-vm-quanta-per-tick: [Integer])
       identity: 'kontinuum.concurrency-profile-config.record))

(define-type (ConcurrencyProfileContract @ Type.)
  identity: 'kontinuum.concurrency-profile-config
  .element?: (lambda (x)
               (and (element? ConcurrencyProfileRecord x)
                    (element? ConcurrencyBoundsConstraint x))))

(define-type (MemoryWatermarkConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (>= (.@ v max-unified-mb) 0)
                    (>= (.@ v soft-pct) 50)
                    (< (.@ v soft-pct) (.@ v hard-pct))
                    (< (.@ v hard-pct) (.@ v crit-pct))
                    (<= (.@ v crit-pct) 100)
                    (>= (.@ v probe-interval-ms) 10)
                    (>= (.@ v rolling-cold-layers) 0))))

(define-type MemoryEnvelopeRecord
  (.cc (Record profile-id: [Symbol]
               max-unified-mb: [Integer]
               soft-pct: [Integer]
               hard-pct: [Integer]
               crit-pct: [Integer]
               probe-interval-ms: [Integer]
               preempt-on-hard?: [Bool]
               rolling-cold-layers: [Integer])
       identity: 'kontinuum.memory-envelope-config.record))

(define-type (MemoryEnvelopeContract @ Type.)
  identity: 'kontinuum.memory-envelope-config
  .element?: (lambda (x)
               (and (element? MemoryEnvelopeRecord x)
                    (element? MemoryWatermarkConstraint x))))

(define-type (ModelRuntimeConfigType @ Type.)
  .element?: (lambda (x) (element? ModelRuntimeConfigContract x)))
(define-type (HardwareProfileConfigType @ Type.)
  .element?: (lambda (x) (element? HardwareProfileContract x)))
(define-type (KernelDispatchProfileConfigType @ Type.)
  .element?: (lambda (x) (element? KernelDispatchProfileContract x)))
(define-type (KernelProfileConfigType @ Type.)
  .element?: (lambda (x) (element? KernelProfileContract x)))
(define-type (ServingProfileConfigType @ Type.)
  .element?: (lambda (x) (element? ServingProfileContract x)))
(define-type (ConcurrencyProfileConfigType @ Type.)
  .element?: (lambda (x) (element? ConcurrencyProfileContract x)))
(define-type (MemoryEnvelopeConfigType @ Type.)
  .element?: (lambda (x) (element? MemoryEnvelopeContract x)))
(define-type (GovernanceFloorConfigType @ Type.)
  .element?: (lambda (x) (element? GovernanceFloorContract x)))

(define-type KernelProfileOrDispatchType
  (Or KernelDispatchProfileConfigType KernelProfileConfigType))

(define-type (ProfileBundleBoundsConstraint @ Type.)
  .element?: (lambda (v)
               (and (object? v)
                    (>= (.@ v generation) 1)
                    (>= (.@ v actual-ssm-pool-slots) -1))))

(define-type ProfileBundleRecord
  (.cc (Record model-profile: [ModelRuntimeConfigType]
               hardware-profile: [HardwareProfileConfigType]
               kernel-profile: [KernelProfileOrDispatchType]
               serving-profile: [ServingProfileConfigType]
               concurrency-profile: [ConcurrencyProfileConfigType]
               memory-envelope: [MemoryEnvelopeConfigType]
               governance-floor: [GovernanceFloorConfigType]
               actual-ssm-pool-slots: [Integer]
               generation: [Integer])
       identity: 'kontinuum.profile-bundle-config.record))

(define-type (ProfileBundleContract @ Type.)
  identity: 'kontinuum.profile-bundle-config
  .element?: (lambda (x)
               (and (element? ProfileBundleRecord x)
                    (element? ProfileBundleBoundsConstraint x))))

(define-type (ProfileBundleConfigType @ Type.)
  .element?: (lambda (x) (element? ProfileBundleContract x)))

(define-type BundleValidationResult
  (Or (Exactly 'ok) SlotSpecList))

(define-type MaybeModelRuntimeConfigType
  (Or ModelRuntimeConfigType (Exactly #f)))

(define-type InferenceProfilesScopeType
  (.cc (Record slot-specs: [SlotSpecList]
               default-slots: [Object]
               governance-floor: [Object]
               exec: [Object]
               tiering: [Object]
               assurance: [Object]
               registry: [ProfileCatalogObject]
               ModelConfig.: [ModelRuntimeConfigType]
               HardwareConfig.: [HardwareProfileConfigType]
               KernelDispatchConfig.: [KernelDispatchProfileConfigType]
               KernelProfile.: [KernelProfileConfigType]
               ModelProfile.: [ModelRuntimeConfigType]
               HardwareProfile.: [HardwareProfileConfigType]
               KernelDispatchProfile.: [KernelDispatchProfileConfigType]
               ServingProfile.: [ServingProfileConfigType]
               ConcurrencyProfile.: [ConcurrencyProfileConfigType]
               MemoryEnvelopeProfile.: [MemoryEnvelopeConfigType]
               SpeculationProfile.: [SpeculationProfileConfigType]
               GqaCodeEditSpecProfile.: [SpeculationProfileConfigType]
               HybridSsmSpecProfile.: [SpeculationProfileConfigType]
               TightMem4GBSpecProfile.: [SpeculationProfileConfigType]
               Qwen4MoeModelProfile.: [ModelRuntimeConfigType]
               Qwen4MoeMxfp4ModelProfile.: [ModelRuntimeConfigType]
               Qwen4MoePtq1ModelProfile.: [ModelRuntimeConfigType]
               Qwen4MoeSpecProfile.: [SpeculationProfileConfigType]
               ModelProfileCatalog: [ProfileCatalogObject]
               list-model-profiles:
                 [(.cc Function. inputs: [] outputs: [(List Symbol)])]
               resolve-model-profile:
                 [(.cc Function. inputs: [Symbol] outputs: [MaybeModelRuntimeConfigType])]
               ModelProfileClass: [Object]
               HardwareProfileClass: [Object]
               KernelDispatchProfileClass: [Object]
               KernelProfileClass: [Object]
               SpeculationProfileClass: [Object]
               HybridSsmSpecProfileClass: [Object]
               ServingProfileClass: [Object]
               ConcurrencyProfileClass: [Object]
               MemoryEnvelopeProfileClass: [Object]
               ProfileBundleClass: [Object]
               DtypeCapability.: [DtypeCapabilityType]
               DtypeCapabilityClass: [Object]
               TargetKernelMatrix.: [TargetKernelMatrixType]
               TargetKernelMatrixClass: [Object]
               AppleM2ProCapabilityMatrix.: [TargetKernelMatrixType]
               AppleM4MaxCapabilityMatrix.: [TargetKernelMatrixType]
               CudaSm90CapabilityMatrix.: [TargetKernelMatrixType]
               PortableCpuCapabilityMatrix.: [TargetKernelMatrixType]
               profile-validated:
                 [(.cc Function. inputs: [Object] outputs: [Object])]
               profile-lowered:
                 [(.cc Function. inputs: [Object] outputs: [Object])]
               profile-derive:
                 [(.cc Function. inputs: [Object SlotSpecList] outputs: [Object])]
               spec-profile-lowered:
                 [(.cc Function. inputs: [SpeculationProfileConfigType] outputs: [SpeculationPolicyDescType])]
               spec-profile-admit:
                 [(.cc Function. inputs: [SpeculationProfileConfigType Integer] outputs: [SpeculationPolicyDescType])]
               select-spec-profile-for-arch:
                 [(.cc Function. inputs: [Symbol SpeculationProfileConfigType] outputs: [SpeculationPolicyDescType])]
               admit-spec-profile-for-regime:
                 [(.cc Function. inputs: [Symbol SpeculationProfileConfigType Integer] outputs: [SpeculationPolicyDescType])]
               matrix-row-for-dtype:
                 [(.cc Function. inputs: [TargetKernelMatrixType Symbol] outputs: [Object])]
               matrix-supports?:
                 [(.cc Function. inputs: [TargetKernelMatrixType Symbol Symbol] outputs: [Bool])]
               resolve-kernel-capability:
                 [(.cc Function. inputs: [TargetKernelMatrixType Symbol Symbol Symbol] outputs: [Object])]
               SpeculationConfig.: [SpeculationProfileConfigType]
               GqaCodeEditSpecConfig.: [SpeculationProfileConfigType]
               HybridSsmSpecConfig.: [SpeculationProfileConfigType]
               TightMem4GBSpecConfig.: [SpeculationProfileConfigType]
               ServingConfig.: [ServingProfileConfigType]
               ConcurrencyConfig.: [ConcurrencyProfileConfigType]
               MemoryEnvelopeConfig.: [MemoryEnvelopeConfigType]
               ProfileBundle.: [ProfileBundleConfigType]
               slot-schema:
                 [(.cc Function. inputs: [Symbol] outputs: [SlotSpecList])]
               derive-config:
                 [(.cc Function. inputs: [Object SlotSpecList] outputs: [Object])]
               compose-bundle:
                 [(.cc Function. inputs: [ModelRuntimeConfigType HardwareProfileConfigType KernelProfileOrDispatchType ServingProfileConfigType GovernanceFloorConfigType]
                       outputs: [ProfileBundleConfigType])]
               validate-bundle:
                 [(.cc Function. inputs: [ProfileBundleConfigType] outputs: [BundleValidationResult])]
               explain-bundle:
                 [(.cc Function. inputs: [ProfileBundleConfigType] outputs: [SlotSpecList])]
               lower-kernel-profile:
                 [(.cc Function. inputs: [KernelProfileConfigType] outputs: [KernelProfileDescType])]
               lower-spec-profile:
                 [(.cc Function. inputs: [SpeculationProfileConfigType] outputs: [SpeculationPolicyDescType])]
               lower-bundle:
                 [(.cc Function. inputs: [ProfileBundleConfigType] outputs: [CompiledRuntimeProfileType])]
               patch-bundle:
                 [(.cc Function. inputs: [ProfileBundleConfigType SlotSpecList] outputs: [ProfileBundleConfigType])])
       identity: 'inference/scope
       sealed: #t))
