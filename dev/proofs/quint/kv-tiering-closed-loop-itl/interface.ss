;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export KvTieringClosedLoopItlProof)

(.def KvTieringClosedLoopItlProof
  identity: 'kv-tiering-closed-loop-itl
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.kv-tiering-closed-loop-itl)
  core:
  (.o admissions: (.o)
      scope-contract: KvTieringClosedLoopItlProofScopeType
      exports:
      (.o descriptor: impl.KvTieringClosedLoopItlDescriptor))
  features: (.o))
