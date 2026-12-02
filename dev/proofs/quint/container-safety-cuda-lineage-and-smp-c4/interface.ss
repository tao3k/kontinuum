;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ContainerSafetyCudaLineageAndSmpC4Proof)

(.def ContainerSafetyCudaLineageAndSmpC4Proof
  identity: 'container-safety-cuda-lineage-and-smp-c4
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.container-safety-cuda-lineage-and-smp-c4)
  core:
  (.o admissions: (.o)
      scope-contract: ContainerSafetyCudaLineageAndSmpC4ProofScopeType
      exports:
      (.o descriptor: impl.ContainerSafetyCudaLineageAndSmpC4Descriptor
          funflow: impl.ContainerSafetyCudaLineageAndSmpC4Funflow))
  features: (.o))
