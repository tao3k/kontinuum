;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ShannonBoundaryOpenTuningProof)

(.def ShannonBoundaryOpenTuningProof
  identity: 'shannon-boundary-open-tuning
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.shannon-boundary-capacity
          kontinuum.cap.anti-reward-hacking-envelope
          kontinuum.cap.open-weaver-marlin-protocol)
  core:
  (.o admissions: (.o)
      scope-contract: ShannonBoundaryOpenTuningProofScopeType
      exports:
      (.o descriptor: impl.ShannonBoundaryOpenTuningDescriptor
          funflow: impl.ShannonBoundaryOpenTuningFunflow))
  features: (.o))
