;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export FanoutPersistentWorkerPoolProof)

(.def FanoutPersistentWorkerPoolProof
  identity: 'fanout-persistent-worker-pool
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.fanout-persistent-worker-pool)
  core:
  (.o admissions: (.o)
      scope-contract: FanoutPersistentWorkerPoolProofScopeType
      exports:
      (.o descriptor: impl.FanoutPersistentWorkerPoolDescriptor
          funflow: impl.FanoutPersistentWorkerPoolFunflow))
  features: (.o))
