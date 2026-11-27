;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export InferenceProfiles)

(.def InferenceProfiles
  identity: 'inference-profiles
  tags: '(kontinuum kontinuum.layer.profile kontinuum.profile.registry)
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
          registry: impl.KontinuumProfileRegistry))
  features: (.o))
