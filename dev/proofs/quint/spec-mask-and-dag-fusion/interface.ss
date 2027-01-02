;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SpecMaskAndDagFusionProof)

(.def SpecMaskAndDagFusionProof
  identity: 'spec-mask-and-dag-fusion
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.spec-mask-and-dag-fusion)
  core:
  (.o admissions: (.o)
      scope-contract: SpecMaskAndDagFusionProofScopeType
      exports:
      (.o descriptor: impl.SpecMaskAndDagFusionDescriptor
          funflow: impl.SpecMaskAndDagFusionFunflow))
  features: (.o))
