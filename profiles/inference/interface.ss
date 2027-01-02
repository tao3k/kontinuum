;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "interface-queries.ss"
        (prefix-in "objects.ss" impl.))
(export InferenceProfiles (import: "interface-queries.ss"))

(.def InferenceProfiles
  identity: 'inference
  tags: '(kontinuum
          kontinuum.layer.profile
          kontinuum.profile.registry
          kontinuum.profile.self-tuning)
  profile-catalog: impl.KontinuumProfileRegistry
  core: (.o admissions: (.o)
            scope-contract: InferenceProfilesScopeType
            exports: InferenceProfilesExports)
  features: (.o))
