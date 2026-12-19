;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export PlasSchedulerFairnessProof)

(.def PlasSchedulerFairnessProof
  identity: 'plas-scheduler-fairness
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.plas-scheduler-fairness)
  core:
  (.o admissions: (.o)
      scope-contract: PlasSchedulerFairnessProofScopeType
      exports:
      (.o descriptor: impl.PlasSchedulerFairnessDescriptor
          funflow: impl.PlasSchedulerFairnessFunflow))
  features: (.o))
