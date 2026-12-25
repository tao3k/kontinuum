;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export C4GraphKvCacheProof)

(.def C4GraphKvCacheProof
  identity: 'c4-graph-kv-cache
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.stratum-graph-kv)
  core:
  (.o admissions: (.o)
      scope-contract: C4GraphKvCacheProofScopeType
      exports:
      (.o descriptor: impl.C4GraphKvCacheDescriptor))
  features: (.o))
