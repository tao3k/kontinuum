;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export FanoutBatchSamplerAndCudaPtq1Proof)

(.def FanoutBatchSamplerAndCudaPtq1Proof
  identity: 'fanout-batch-sampler-and-cuda-ptq1
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.fanout-batch-sampler-and-cuda-ptq1)
  core:
  (.o admissions: (.o)
      scope-contract: FanoutBatchSamplerAndCudaPtq1ProofScopeType
      exports:
      (.o descriptor: impl.FanoutBatchSamplerAndCudaPtq1Descriptor))
  features: (.o))
