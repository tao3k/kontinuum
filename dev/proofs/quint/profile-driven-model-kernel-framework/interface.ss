;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ProfileDrivenModelKernelFrameworkProof)

(.def ProfileDrivenModelKernelFrameworkProof
  identity: 'profile-driven-model-kernel-framework
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.profile-driven-model-kernel-framework)
  core:
  (.o admissions: (.o)
      scope-contract: ProfileDrivenModelKernelFrameworkProofScopeType
      exports:
      (.o descriptor: impl.ProfileDrivenModelKernelFrameworkDescriptor
          funflow: impl.ProfileDrivenModelKernelFrameworkFunflow))
  features: (.o))
