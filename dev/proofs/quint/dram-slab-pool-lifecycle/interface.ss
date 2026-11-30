;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export DramSlabPoolLifecycleProof)

(.def DramSlabPoolLifecycleProof
  identity: 'dram-slab-pool-lifecycle
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.dram-slab-pool-lifecycle)
  core:
  (.o admissions: (.o)
      scope-contract: DramSlabPoolLifecycleProofScopeType
      exports:
      (.o descriptor: impl.DramSlabPoolLifecycleDescriptor))
  features: (.o))
