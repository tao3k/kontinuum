;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export MetalFrontierFusionProof)

(.def MetalFrontierFusionProof
  identity: 'metal-frontier-fusion
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.metal-frontier-fusion)
  core:
  (.o admissions: (.o)
      scope-contract: MetalFrontierFusionProofScopeType
      exports:
      (.o descriptor: impl.MetalFrontierFusionDescriptor))
  features: (.o))
