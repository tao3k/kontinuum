;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export ConcurrentSpecBatchProof)

(.def ConcurrentSpecBatchProof
  identity: 'concurrent-spec-batch
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.concurrent-spec-batch)
  core:
  (.o admissions: (.o)
      scope-contract: ConcurrentSpecBatchProofScopeType
      exports:
      (.o descriptor: impl.ConcurrentSpecBatchDescriptor))
  features: (.o))
