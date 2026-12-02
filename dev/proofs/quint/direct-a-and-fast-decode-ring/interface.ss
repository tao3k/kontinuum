;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export DirectAFastDecodeRingProof)

(.def DirectAFastDecodeRingProof
  identity: 'direct-a-and-fast-decode-ring
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.direct-a-and-fast-decode-ring)
  core:
  (.o admissions: (.o)
      scope-contract: DirectAFastDecodeRingProofScopeType
      exports:
      (.o descriptor: impl.DirectAFastDecodeRingDescriptor))
  features: (.o))
