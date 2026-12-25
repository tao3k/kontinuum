;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export LoopedSelfSpecDynamicDepthProof)

(.def LoopedSelfSpecDynamicDepthProof
  identity: 'looped-self-spec-dynamic-depth
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.looped-self-spec-dynamic-depth)
  core:
  (.o admissions: (.o)
      scope-contract: LoopedSelfSpecDynamicDepthProofScopeType
      exports:
      (.o descriptor: impl.LoopedSelfSpecDynamicDepthDescriptor
          funflow: impl.LoopedSelfSpecDynamicDepthFunflow))
  features: (.o))
