;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Ptq1RooflineStressRegimeProof)

(.def Ptq1RooflineStressRegimeProof
  identity: 'ptq1-roofline-stress-regime
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.ptq1-roofline-stress-regime)
  core:
  (.o admissions: (.o)
      scope-contract: Ptq1RooflineStressRegimeProofScopeType
      exports:
      (.o descriptor: impl.Ptq1RooflineStressRegimeDescriptor))
  features: (.o))
