;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export BpeTokenizerUtf8AndFanoutProof)

(.def BpeTokenizerUtf8AndFanoutProof
  identity: 'bpe-tokenizer-utf8-and-fanout
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.bpe-tokenizer-utf8-and-fanout)
  core:
  (.o admissions: (.o)
      scope-contract: BpeTokenizerUtf8AndFanoutProofScopeType
      exports:
      (.o descriptor: impl.BpeTokenizerUtf8AndFanoutDescriptor
          funflow: impl.BpeTokenizerUtf8AndFanoutFunflow))
  features: (.o))
