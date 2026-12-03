;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ComposableContinuationProgramAndPlanIrProof)

(.def ComposableContinuationProgramAndPlanIrProof
  identity: 'composable-continuation-program-and-plan-ir
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.composable-continuation-program-and-plan-ir)
  core:
  (.o admissions: (.o)
      scope-contract: ComposableContinuationProgramAndPlanIrProofScopeType
      exports:
      (.o descriptor: impl.ComposableContinuationProgramAndPlanIrDescriptor
          funflow: impl.ComposableContinuationProgramAndPlanIrFunflow))
  features: (.o))
