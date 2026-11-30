;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export TransactionalPlanRollbackProof)

(.def TransactionalPlanRollbackProof
  identity: 'transactional-plan-rollback
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.transactional-sse
          kontinuum.cap.selective-invalidation)
  core:
  (.o admissions: (.o)
      scope-contract: TransactionalPlanProofScopeType
      exports:
      (.o descriptor: impl.TransactionalPlanRollbackDescriptor))
  features: (.o))
