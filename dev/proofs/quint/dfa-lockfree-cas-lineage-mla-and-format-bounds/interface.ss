;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export DfaLockFreeCasLineageMlaAndFormatBoundsProof)

(.def DfaLockFreeCasLineageMlaAndFormatBoundsProof
  identity: 'dfa-lockfree-cas-lineage-mla-and-format-bounds
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.dfa-lockfree-cas-lineage-mla-and-format-bounds)
  core:
  (.o admissions: (.o)
      scope-contract: DfaLockFreeCasLineageMlaAndFormatBoundsProofScopeType
      exports:
      (.o descriptor: impl.DfaLockFreeCasLineageMlaAndFormatBoundsDescriptor
          funflow: impl.DfaLockFreeCasLineageMlaAndFormatBoundsFunflow))
  features: (.o))
