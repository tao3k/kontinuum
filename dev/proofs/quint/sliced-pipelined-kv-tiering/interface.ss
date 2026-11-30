;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SlicedPipelinedKvTieringProof)

(.def SlicedPipelinedKvTieringProof
  identity: 'sliced-pipelined-kv-tiering
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.sliced-pipelined-kv-tiering)
  core:
  (.o admissions: (.o)
      scope-contract: SlicedPipelinedKvTieringProofScopeType
      exports:
      (.o descriptor: impl.SlicedPipelinedKvTieringDescriptor))
  features: (.o))
