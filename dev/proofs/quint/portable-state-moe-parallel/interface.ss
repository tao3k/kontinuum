;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export PortableStateMoeParallelProof)

(.def PortableStateMoeParallelProof
  identity: 'portable-state-moe-parallel
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.portable-state-moe-parallel)
  core:
  (.o admissions: (.o)
      scope-contract: PortableStateMoeParallelProofScopeType
      exports:
      (.o descriptor: impl.PortableStateMoeParallelDescriptor))
  features: (.o))
