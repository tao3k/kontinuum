;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Q2tMmapAndPreludeSkipProof)

(.def Q2tMmapAndPreludeSkipProof
  identity: 'q2t-mmap-and-prelude-skip
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.q2t-mmap-and-prelude-skip)
  core:
  (.o admissions: (.o)
      scope-contract: Q2tMmapAndPreludeSkipProofScopeType
      exports:
      (.o descriptor: impl.Q2tMmapAndPreludeSkipDescriptor
          funflow: impl.Q2tMmapAndPreludeSkipFunflow))
  features: (.o))
