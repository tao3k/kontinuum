;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export AsyncPrefetchEnvelopeItlProof)

(.def AsyncPrefetchEnvelopeItlProof
  identity: 'async-prefetch-envelope-itl
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.async-prefetch-envelope-itl)
  core:
  (.o admissions: (.o)
      scope-contract: AsyncPrefetchEnvelopeItlProofScopeType
      exports:
      (.o descriptor: impl.AsyncPrefetchEnvelopeItlDescriptor))
  features: (.o))
