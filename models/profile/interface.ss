;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export ModelProfile
        (import: "types.ss")
        (import: "objects.ss"))

(.def ModelProfile
  identity: 'profile
  tags: '(kontinuum kontinuum.layer.model kontinuum.cap.model-profile)
  core:
  (.o admissions: (.o)
      scope-contract: ModelProfileScopeType
      exports:
      (export-impl-slots impl.
        ModelProfile.
        derive-model-profile
        lower-model-profile
        lower-model-plan))
  features: (.o))
