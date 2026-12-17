;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .@ .ref .all-slots object? force-object)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export InferenceProfiles
        inference-profile-export-known?
        inference-profile-export-ref
        inference-profile-tag-known?
        inference-profile-export-count
        inference-profiles-interface-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(.def InferenceProfiles
  identity: 'inference
  tags: '(kontinuum
          kontinuum.layer.profile
          kontinuum.profile.registry
          kontinuum.profile.self-tuning)
  profile-catalog: impl.KontinuumProfileRegistry
  core:
  (.o admissions: (.o)
      scope-contract: InferenceProfilesScopeType
      exports:
      (.o slot-specs: impl.KontinuumSlotSpecs
          default-slots: impl.KontinuumDefaultSlots
          governance-floor: impl.KontinuumGovernanceFloor
          exec: impl.KontinuumExecProfiles
          tiering: impl.KontinuumTieringProfiles
          assurance: impl.KontinuumAssuranceProfiles
          registry: impl.KontinuumProfileRegistry
          ModelConfig.: impl.ModelConfig.
          HardwareConfig.: impl.HardwareConfig.
          KernelDispatchConfig.: impl.KernelDispatchConfig.
          KernelProfile.: impl.KernelProfile.
          ModelProfile.: impl.ModelProfile.
          HardwareProfile.: impl.HardwareProfile.
          KernelDispatchProfile.: impl.KernelDispatchProfile.
          ServingProfile.: impl.ServingProfile.
          ConcurrencyProfile.: impl.ConcurrencyProfile.
          MemoryEnvelopeProfile.: impl.MemoryEnvelopeProfile.
          SpeculationProfile.: impl.SpeculationProfile.
          GqaCodeEditSpecProfile.: impl.GqaCodeEditSpecProfile.
          HybridSsmSpecProfile.: impl.HybridSsmSpecProfile.
          TightMem4GBSpecProfile.: impl.TightMem4GBSpecProfile.
          Qwen4MoeModelProfile.: impl.Qwen4MoeModelProfile.
          Qwen4MoeMxfp4ModelProfile.: impl.Qwen4MoeMxfp4ModelProfile.
          Qwen4MoePtq1ModelProfile.: impl.Qwen4MoePtq1ModelProfile.
          Qwen4MoeSpecProfile.: impl.Qwen4MoeSpecProfile.
          ModelProfileCatalog: impl.ModelProfileCatalog
          list-model-profiles: impl.list-model-profiles
          resolve-model-profile: impl.resolve-model-profile
          ModelProfileClass: impl.ModelProfileClass
          HardwareProfileClass: impl.HardwareProfileClass
          KernelDispatchProfileClass: impl.KernelDispatchProfileClass
          KernelProfileClass: impl.KernelProfileClass
          SpeculationProfileClass: impl.SpeculationProfileClass
          HybridSsmSpecProfileClass: impl.HybridSsmSpecProfileClass
          ServingProfileClass: impl.ServingProfileClass
          ConcurrencyProfileClass: impl.ConcurrencyProfileClass
          MemoryEnvelopeProfileClass: impl.MemoryEnvelopeProfileClass
          ProfileBundleClass: impl.ProfileBundleClass
          DtypeCapability.: impl.DtypeCapability.
          DtypeCapabilityClass: impl.DtypeCapabilityClass
          TargetKernelMatrix.: impl.TargetKernelMatrix.
          TargetKernelMatrixClass: impl.TargetKernelMatrixClass
          AppleM2ProCapabilityMatrix.: impl.AppleM2ProCapabilityMatrix.
          AppleM4MaxCapabilityMatrix.: impl.AppleM4MaxCapabilityMatrix.
          CudaSm90CapabilityMatrix.: impl.CudaSm90CapabilityMatrix.
          PortableCpuCapabilityMatrix.: impl.PortableCpuCapabilityMatrix.
          profile-validated: impl.profile-validated
          profile-lowered: impl.profile-lowered
          profile-derive: impl.profile-derive
          spec-profile-lowered: impl.spec-profile-lowered
          spec-profile-admit: impl.spec-profile-admit
          select-spec-profile-for-arch: impl.select-spec-profile-for-arch
          admit-spec-profile-for-regime: impl.admit-spec-profile-for-regime
          matrix-row-for-dtype: impl.matrix-row-for-dtype
          matrix-supports?: impl.matrix-supports?
          resolve-kernel-capability: impl.resolve-kernel-capability
          SpeculationConfig.: impl.SpeculationConfig.
          GqaCodeEditSpecConfig.: impl.GqaCodeEditSpecConfig.
          HybridSsmSpecConfig.: impl.HybridSsmSpecConfig.
          TightMem4GBSpecConfig.: impl.TightMem4GBSpecConfig.
          ServingConfig.: impl.ServingConfig.
          ConcurrencyConfig.: impl.ConcurrencyConfig.
          MemoryEnvelopeConfig.: impl.MemoryEnvelopeConfig.
          ProfileBundle.: impl.ProfileBundle.
          slot-schema: impl.slot-schema
          derive-config: impl.derive-config
          compose-bundle: impl.compose-bundle
          validate-bundle: impl.validate-bundle
          explain-bundle: impl.explain-bundle
          lower-kernel-profile: impl.lower-kernel-profile
          lower-spec-profile: impl.lower-spec-profile
          lower-bundle: impl.lower-bundle
          patch-bundle: impl.patch-bundle))
  features: (.o))

;; Eager load-time POO materialization for multicore (p4/p8) thread safety.
(for-each force-object
          (list InferenceProfiles
                (.@ InferenceProfiles core)
                (.@ (.@ InferenceProfiles core) admissions)
                (.@ (.@ InferenceProfiles core) exports)
                (.@ InferenceProfiles features)))

;; Load-time immutable O(1) `eq?` LUT over all exported `InferenceProfiles` slots
;; and canonical tags (read-only after init; avoids dynamic POO slot walks on hot reads).
(def +inference-profile-export-table+
  (let ((ht (make-hash-table-eq))
        (ex (.@ (.@ InferenceProfiles core) exports)))
    (for-each (lambda (s) (hash-put! ht s (.ref ex s)))
              (.all-slots ex))
    ht))

(def +inference-profile-export-count+
  (hash-length +inference-profile-export-table+))

(def +inference-profile-tags-set+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (tag) (hash-put! ht tag #t))
              (.@ InferenceProfiles tags))
    ht))

(def (inference-profile-export-known? sym) => :boolean
  (and (symbol? sym)
       (hash-key? +inference-profile-export-table+ sym)))

(def (inference-profile-export-ref sym)
  (unless (symbol? sym)
    (error "inference-profile-export-ref: expected symbol" sym))
  (let ((hit (hash-get +inference-profile-export-table+ sym)))
    (if (hash-key? +inference-profile-export-table+ sym)
      hit
      (error "inference-profile-export-ref: unknown export slot" sym))))

(def (inference-profile-tag-known? tag) => :boolean
  (and (symbol? tag)
       (hash-key? +inference-profile-tags-set+ tag)))

(def (inference-profile-export-count) => :fixnum
  (:- +inference-profile-export-count+ :fixnum))

(def (inference-profiles-interface-sealed?) => :boolean
  (and (object? InferenceProfiles)
       (eq? (.@ InferenceProfiles identity) 'inference)
       (eq? (.@ (.@ InferenceProfiles core) scope-contract) InferenceProfilesScopeType)
       (eq? (.@ InferenceProfiles profile-catalog)
            (hash-get +inference-profile-export-table+ 'registry))
       (fx= +inference-profile-export-count+ 73)))
