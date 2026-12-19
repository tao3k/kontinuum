;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export MmapDecoupledSsmPoolProof)

(.def MmapDecoupledSsmPoolProof
  identity: 'mmap-decoupled-ssm-pool
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.mmap-decoupled-ssm-pool)
  core:
  (.o admissions: (.o)
      scope-contract: MmapDecoupledSsmPoolProofScopeType
      exports:
      (.o descriptor: impl.MmapDecoupledSsmPoolDescriptor
          funflow: impl.MmapDecoupledSsmPoolFunflow))
  features: (.o))
