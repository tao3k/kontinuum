;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export HybridSsmSimdLineageRollbackProof)

(.def HybridSsmSimdLineageRollbackProof
  identity: 'hybrid-ssm-simd-lineage-rollback
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.hybrid-ssm-simd-lineage-rollback)
  core:
  (.o admissions: (.o)
      scope-contract: HybridSsmSimdLineageRollbackProofScopeType
      exports:
      (.o descriptor: impl.HybridSsmSimdLineageRollbackDescriptor))
  features: (.o))
