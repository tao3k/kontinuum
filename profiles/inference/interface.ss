;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export InferenceProfiles)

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
