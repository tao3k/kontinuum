;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export CowDramDedupTieringProof)

(.def CowDramDedupTieringProof
  identity: 'cow-dram-dedup-tiering
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.cow-dram-dedup-tiering)
  core:
  (.o admissions: (.o)
      scope-contract: CowDramDedupTieringProofScopeType
      exports:
      (.o descriptor: impl.CowDramDedupTieringDescriptor))
  features: (.o))
