;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Strictly Typed Gerbil-POO Contracts for `Profiles.inference`
;;; (ZERO `Any` / `:t` types, ZERO legacy `ObjectContract.`). Every profile axis
;;; is a declarative POO Config constrained by a native `:clan/poo/type` `Record`
;;; plus refinement `Type.` and lowered to POO-lowered AOT.

(import (only-in :clan/poo/object .cc .o .@ object? force-object)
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
        InferenceProfilesScopeType
        inference-enum-valid?
        kernel-matrix-rows-coherent?
        memory-watermarks-ordered?
        speculation-bounds-coherent?
        hardware-bounds-coherent?
        concurrency-bounds-coherent?)

;; Load-time immutable O(1) eq? symbol sets replacing linear Or/Exactly chains.
(def (%make-eq-set syms)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) syms)
    ht))

(def +state-kind-set+      (%make-eq-set '(paged-kv mla-latent ssm-snapshot)))
(def +backend-set+         (%make-eq-set '(apple-metal cuda portable-cpu)))
(def +weight-mem-mode-set+ (%make-eq-set '(mmap-q2t mmap-raw resident)))
(def +kv-dtype-set+        (%make-eq-set '(q8_0 f16 f32)))
(def +prefix-publish-set+  (%make-eq-set '(block-aligned exact-boundary)))
(def +tier3-mode-set+      (%make-eq-set '(kslab-only kslab-plus-kssm)))

(def +inference-enum-sets+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'state-kind      +state-kind-set+)
    (hash-put! ht 'backend         +backend-set+)
    (hash-put! ht 'weight-mem-mode +weight-mem-mode-set+)
    (hash-put! ht 'kv-dtype        +kv-dtype-set+)
    (hash-put! ht 'prefix-publish  +prefix-publish-set+)
    (hash-put! ht 'tier3-mode      +tier3-mode-set+)
    ht))

(def (inference-enum-valid? domain sym) => :boolean
  (if (and (symbol? domain) (symbol? sym))
    (let ((s (hash-ref +inference-enum-sets+ domain #f)))
      (if (and s (hash-ref s sym #f)) #t #f))
    #f))

(def (memory-watermarks-ordered? max-mb soft hard crit probe-ms cold-layers) => :boolean
  (if (and (exact-integer? max-mb) (exact-integer? soft) (exact-integer? hard)
           (exact-integer? crit) (exact-integer? probe-ms) (exact-integer? cold-layers)
           (>= max-mb 0)
           (>= soft 50) (< soft hard) (< hard crit) (<= crit 100)
           (>= probe-ms 10)
           (>= cold-layers 0))
    #t
    #f))

(def (speculation-bounds-coherent? mw mn mx hp os sl sh st srm cg mvr) => :boolean
  (if (and (exact-integer? mw) (exact-integer? mn) (exact-integer? mx)
           (exact-integer? hp) (exact-integer? os) (exact-integer? sl)
           (exact-integer? sh) (exact-integer? st) (exact-integer? srm)
           (exact-integer? cg) (exact-integer? mvr)
           (>= mw 1) (<= mw +spec-alloc-max-w+)
           (>= mn 2) (<= mn mx) (<= mx +spec-alloc-max-ngram+)
           (>= hp 0) (>= os 0)
           (>= sl 1) (>= sh sl) (>= st 1)
           (>= srm 0)
           (>= cg 0) (<= cg 100)
           (>= mvr 16) (<= mvr 1024))
    #t
    #f))

(def (hardware-bounds-coherent? sram ram ssm-pool ssm-ring tier3 workers) => :boolean
  (if (and (exact-integer? sram) (exact-integer? ram) (exact-integer? ssm-pool)
           (exact-integer? ssm-ring) (exact-integer? tier3) (exact-integer? workers)
           (> sram 0) (> ram 0)
           (>= ssm-pool 0) (>= ssm-ring 0) (>= tier3 0)
           (>= workers 1))
    #t
    #f))

(def (concurrency-bounds-coherent? pw psc mbt mbc mbcd mbwd mbs mbsv slabs lanes quanta) => :boolean
  (if (and (exact-integer? pw) (exact-integer? psc) (exact-integer? mbt)
           (exact-integer? mbc) (exact-integer? mbcd) (exact-integer? mbwd)
           (exact-integer? mbs) (exact-integer? mbsv) (exact-integer? slabs)
           (exact-integer? lanes) (exact-integer? quanta)
           (>= pw 1) (<= pw 32)
           (>= psc 16) (<= psc 4096)
           (>= mbt 1) (>= mbc 1) (>= mbcd 1) (>= mbwd 1) (>= mbs 1) (>= mbsv 1)
           (>= slabs 1)
           (>= lanes 0) (<= lanes 4)
           (>= quanta 1) (<= quanta 16))
    #t
    #f))

;; Single-pass O(N + M) kernel matrix row bijection & required-dtype coverage verifier.
;; Replaces O(N^2) list-allocating `filter` loops AND closes duplicate `dtype-sym` collisions.
(def (kernel-matrix-rows-coherent? rows req-d sram-cap full-fast? full-fused?) => :boolean
  (if (and (list? rows) (pair? rows) (list? req-d)
           (exact-integer? sram-cap) (> sram-cap 0))
    (let* ((n     (length rows))
           (slots (make-vector n #f))
           (seen  (make-hash-table-eq)))
      (if (let lp ((xs rows))
            (if (null? xs)
              (let rlp ((ds req-d))
                (if (null? ds)
                  #t
                  (and (symbol? (car ds))
                       (hash-ref seen (car ds) #f)
                       (rlp (cdr ds)))))
              (let ((r (car xs)))
                (if (and (element? DtypeCapabilityContract r)
                         (<= (.@ r max-sram-bytes) sram-cap)
                         (.@ r audit-0ulp?)
                         (or (not full-fast?)
                             (and (.@ r fast-b1-gemv?)
                                  (.@ r fast-b1-swiglu?)
                                  (.@ r fast-b1-multi?)))
                         (or (not full-fused?)
                             (and (.@ r tiled-amx?)
                                  (.@ r fused-swiglu?)
                                  (.@ r fused-multi?))))
                  (let ((slot (.@ r ext-slot))
                        (dsym (.@ r dtype-sym)))
                    (if (and (fixnum? slot) (fx>= slot 0) (fx< slot n)
                             (not (vector-ref slots slot))
                             (not (hash-ref seen dsym #f)))
                      (begin
                        (vector-set! slots slot #t)
                        (hash-put! seen dsym #t)
                        (lp (cdr xs)))
                      #f))
                  #f))))
        #t
        #f))
    #f))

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
                    (speculation-bounds-coherent?
                      (.@ v max-w) (.@ v min-ngram) (.@ v max-ngram)
                      (.@ v hash-probes) (.@ v own-scans)
                      (.@ v ssm-stride-low) (.@ v ssm-stride-high) (.@ v ssm-stride-thresh)
                      (.@ v ssm-ring-max-mib) (.@ v cohort-gate-pct) (.@ v max-verify-rows)))))

(define-type (StateKindSym @ Type.)
  identity: 'kontinuum.inference.state-kind-sym
  .element?: (lambda (x) (and (symbol? x) (if (hash-ref +state-kind-set+ x #f) #t #f))))
(define-type (BackendSym @ Type.)
  identity: 'kontinuum.inference.backend-sym
  .element?: (lambda (x) (and (symbol? x) (if (hash-ref +backend-set+ x #f) #t #f))))
(define-type (WeightMemModeSym @ Type.)
  identity: 'kontinuum.inference.weight-mem-mode-sym
  .element?: (lambda (x) (and (symbol? x) (if (hash-ref +weight-mem-mode-set+ x #f) #t #f))))
(define-type (KvDtypeSym @ Type.)
  identity: 'kontinuum.inference.kv-dtype-sym
  .element?: (lambda (x) (and (symbol? x) (if (hash-ref +kv-dtype-set+ x #f) #t #f))))
(define-type (PrefixPublishSym @ Type.)
  identity: 'kontinuum.inference.prefix-publish-sym
  .element?: (lambda (x) (and (symbol? x) (if (hash-ref +prefix-publish-set+ x #f) #t #f))))
(define-type (Tier3ModeSym @ Type.)
  identity: 'kontinuum.inference.tier3-mode-sym
  .element?: (lambda (x) (and (symbol? x) (if (hash-ref +tier3-mode-set+ x #f) #t #f))))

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
                    (kernel-matrix-rows-coherent?
                      (.@ v dtype-rows)
                      (.@ v required-dtypes)
                      (.@ v max-sram-bytes)
                      (.@ v require-full-fast-b1?)
                      (.@ v require-full-fusion?)))))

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
                    (hardware-bounds-coherent?
                      (.@ v max-sram-bytes) (.@ v ram-mib)
                      (.@ v ssm-pool-mib) (.@ v ssm-ring-max-mib)
                      (.@ v tier3-disk-mib) (.@ v host-workers)))))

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
                    (concurrency-bounds-coherent?
                      (.@ v pool-workers) (.@ v pool-scratch-cap)
                      (.@ v min-batch-tokenize) (.@ v min-batch-c4-compile)
                      (.@ v min-batch-cold-dfa) (.@ v min-batch-warm-dfa)
                      (.@ v min-batch-sample) (.@ v min-batch-spec-verify)
                      (.@ v kv-slice-slabs) (.@ v io-prefetch-lanes)
                      (.@ v cont-vm-quanta-per-tick)))))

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
                    (memory-watermarks-ordered?
                      (.@ v max-unified-mb) (.@ v soft-pct) (.@ v hard-pct)
                      (.@ v crit-pct) (.@ v probe-interval-ms) (.@ v rolling-cold-layers)))))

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

;; Eager load-time POO materialization for multicore (p4/p8) thread safety.
(for-each force-object
          (list StateKindSym BackendSym WeightMemModeSym KvDtypeSym
                PrefixPublishSym Tier3ModeSym
                SpeculationProfileContract SpeculationProfileConfigType
                DtypeCapabilityContract DtypeCapabilityType
                TargetKernelMatrixContract TargetKernelMatrixType
                ModelRuntimeConfigContract ModelRuntimeConfigType
                HardwareProfileContract HardwareProfileConfigType
                KernelDispatchProfileContract KernelDispatchProfileConfigType
                KernelProfileContract KernelProfileConfigType
                ServingProfileContract ServingProfileConfigType
                ConcurrencyProfileContract ConcurrencyProfileConfigType
                MemoryEnvelopeContract MemoryEnvelopeConfigType
                GovernanceFloorContract GovernanceFloorConfigType
                ProfileBundleContract ProfileBundleConfigType
                InferenceProfilesScopeType))
