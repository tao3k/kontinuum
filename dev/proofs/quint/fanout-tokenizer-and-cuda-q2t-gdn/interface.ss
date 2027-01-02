;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export FanoutTokenizerAndCudaQ2tGdnProof)

(.def FanoutTokenizerAndCudaQ2tGdnProof
  identity: 'fanout-tokenizer-and-cuda-q2t-gdn
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.assurance.formal-funflow
          kontinuum.cap.fanout-tokenizer-and-cuda-q2t-gdn)
  core:
  (.o admissions: (.o)
      scope-contract: FanoutTokenizerAndCudaQ2tGdnProofScopeType
      exports:
      (.o descriptor: impl.FanoutTokenizerAndCudaQ2tGdnDescriptor
          funflow: impl.FanoutTokenizerAndCudaQ2tGdnFunflow))
  features: (.o))
