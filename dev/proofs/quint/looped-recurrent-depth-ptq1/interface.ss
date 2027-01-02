;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export LoopedRecurrentDepthPtq1Proof)

(.def LoopedRecurrentDepthPtq1Proof
  identity: 'looped-recurrent-depth-ptq1
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.looped-recurrent-depth-ptq1)
  core:
  (.o admissions: (.o)
      scope-contract: LoopedRecurrentDepthPtq1ProofScopeType
      exports:
      (.o descriptor: impl.LoopedRecurrentDepthPtq1Descriptor))
  features: (.o))
