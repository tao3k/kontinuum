;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export CowSpeculativeTreeVerifierProof)

(.def CowSpeculativeTreeVerifierProof
  identity: 'cow-speculative-tree-verifier
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.cow-speculative-tree)
  core:
  (.o admissions: (.o)
      scope-contract: CowSpeculativeTreeVerifierProofScopeType
      exports:
      (.o descriptor: impl.CowSpeculativeTreeVerifierDescriptor))
  features: (.o))
