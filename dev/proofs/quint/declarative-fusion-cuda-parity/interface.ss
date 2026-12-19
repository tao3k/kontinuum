;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export DeclarativeFusionCudaParityProof)

(.def DeclarativeFusionCudaParityProof
  identity: 'declarative-fusion-cuda-parity
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.declarative-fusion-cuda-parity)
  core:
  (.o admissions: (.o)
      scope-contract: DeclarativeFusionCudaParityProofScopeType
      exports:
      (.o descriptor: impl.DeclarativeFusionCudaParityDescriptor))
  features: (.o))
