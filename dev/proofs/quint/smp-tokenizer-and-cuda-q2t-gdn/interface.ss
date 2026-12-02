;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SmpTokenizerAndCudaQ2tGdnProof)

(.def SmpTokenizerAndCudaQ2tGdnProof
  identity: 'smp-tokenizer-and-cuda-q2t-gdn
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.smp-tokenizer-and-cuda-q2t-gdn)
  core:
  (.o admissions: (.o)
      scope-contract: SmpTokenizerAndCudaQ2tGdnProofScopeType
      exports:
      (.o descriptor: impl.SmpTokenizerAndCudaQ2tGdnDescriptor
          funflow: impl.SmpTokenizerAndCudaQ2tGdnFunflow))
  features: (.o))
