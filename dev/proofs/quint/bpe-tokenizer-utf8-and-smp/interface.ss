;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export BpeTokenizerUtf8AndSmpProof)

(.def BpeTokenizerUtf8AndSmpProof
  identity: 'bpe-tokenizer-utf8-and-smp
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.bpe-tokenizer-utf8-and-smp)
  core:
  (.o admissions: (.o)
      scope-contract: BpeTokenizerUtf8AndSmpProofScopeType
      exports:
      (.o descriptor: impl.BpeTokenizerUtf8AndSmpDescriptor
          funflow: impl.BpeTokenizerUtf8AndSmpFunflow))
  features: (.o))
