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
          models: impl.KontinuumModelProfiles
          hardware: impl.KontinuumHardwareProfiles
          kernels: impl.KontinuumKernelDispatchProfiles
          serving: impl.KontinuumServingProfiles
          bundle-base: impl.ProfileBundle.
          profile-schema: impl.poo-profile-schema
          derive-profile: impl.poo-derive-profile
          diff-profiles: impl.poo-diff-profiles
          compose-bundle: impl.poo-compose-profile-bundle
          lower-bundle: impl.poo-lower-profile-bundle
          validate-bundle: impl.poo-validate-profile-bundle
          explain-bundle: impl.poo-explain-profile
          select-kernel-rule: impl.poo-select-kernel-rule
          apply-tuning-patch: impl.poo-apply-tuning-patch))
  features: (.o))
