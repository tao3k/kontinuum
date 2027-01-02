;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ContainerSafetyCudaLineageAndFanoutC4Proof)

(.def ContainerSafetyCudaLineageAndFanoutC4Proof
  identity: 'container-safety-cuda-lineage-and-fanout-c4
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.container-safety-cuda-lineage-and-fanout-c4)
  core:
  (.o admissions: (.o)
      scope-contract: ContainerSafetyCudaLineageAndFanoutC4ProofScopeType
      exports:
      (.o descriptor: impl.ContainerSafetyCudaLineageAndFanoutC4Descriptor
          funflow: impl.ContainerSafetyCudaLineageAndFanoutC4Funflow))
  features: (.o))
