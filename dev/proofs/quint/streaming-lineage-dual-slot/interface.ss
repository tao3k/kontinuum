;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export StreamingLineageDualSlotProof)

(.def StreamingLineageDualSlotProof
  identity: 'streaming-lineage-dual-slot
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.streaming-lineage-dual-slot)
  core:
  (.o admissions: (.o)
      scope-contract: StreamingLineageDualSlotProofScopeType
      exports:
      (.o descriptor: impl.StreamingLineageDualSlotDescriptor))
  features: (.o))
