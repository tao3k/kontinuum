;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Ptq1Q2tB1TgLutCustodyProof)

(.def Ptq1Q2tB1TgLutCustodyProof
  identity: 'ptq1-q2t-b1-tglut-custody
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.ptq1-q2t-b1-tglut-custody)
  core:
  (.o admissions: (.o)
      scope-contract: Ptq1Q2tB1TgLutCustodyProofScopeType
      exports:
      (.o descriptor: impl.Ptq1Q2tB1TgLutCustodyDescriptor
          funflow: impl.Ptq1Q2tB1TgLutCustodyFunflow))
  features: (.o))
