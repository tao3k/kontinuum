;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Ptq1Q2tDagCustodyProof)

(.def Ptq1Q2tDagCustodyProof
  identity: 'ptq1-q2t-dag-custody
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.ptq1-q2t-dag-custody)
  core:
  (.o admissions: (.o)
      scope-contract: Ptq1Q2tDagCustodyProofScopeType
      exports:
      (.o descriptor: impl.Ptq1Q2tDagCustodyDescriptor))
  features: (.o))
