;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export DtypeTraitsQuantSafetyProof)

(.def DtypeTraitsQuantSafetyProof
  identity: 'dtype-traits-quant-safety
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.dtype-traits-quant-safety)
  core:
  (.o admissions: (.o)
      scope-contract: DtypeTraitsQuantSafetyProofScopeType
      exports:
      (.o descriptor: impl.DtypeTraitsQuantSafetyDescriptor
          funflow: impl.DtypeTraitsQuantSafetyFunflow))
  features: (.o))
