;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ClosedLoopDagAndSplitkProof)

(.def ClosedLoopDagAndSplitkProof
  identity: 'closed-loop-dag-and-splitk
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.closed-loop-dag-and-splitk)
  core:
  (.o admissions: (.o)
      scope-contract: ClosedLoopDagAndSplitkProofScopeType
      exports:
      (.o descriptor: impl.ClosedLoopDagAndSplitkDescriptor))
  features: (.o))
