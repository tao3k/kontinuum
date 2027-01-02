;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SpecBatchCoexecPackingProof)

(.def SpecBatchCoexecPackingProof
  identity: 'spec-batch-coexec-packing
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.spec-batch-coexec-packing)
  core:
  (.o admissions: (.o)
      scope-contract: SpecBatchCoexecPackingProofScopeType
      exports:
      (.o descriptor: impl.SpecBatchCoexecPackingDescriptor
          funflow: impl.SpecBatchCoexecPackingFunflow))
  features: (.o))
