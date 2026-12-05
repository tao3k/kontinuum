;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SmpPersistentWorkerPoolProof)

(.def SmpPersistentWorkerPoolProof
  identity: 'smp-persistent-worker-pool
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.smp-persistent-worker-pool)
  core:
  (.o admissions: (.o)
      scope-contract: SmpPersistentWorkerPoolProofScopeType
      exports:
      (.o descriptor: impl.SmpPersistentWorkerPoolDescriptor
          funflow: impl.SmpPersistentWorkerPoolFunflow))
  features: (.o))
