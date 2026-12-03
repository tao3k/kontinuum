;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export InferenceProfiles)

(.def InferenceProfiles
  identity: 'inference-profiles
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
          lower-bundle: impl.lower-bundle
          patch-bundle: impl.patch-bundle))
  features: (.o))
