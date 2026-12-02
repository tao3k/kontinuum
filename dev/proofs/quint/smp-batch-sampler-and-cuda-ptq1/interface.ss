;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export SmpBatchSamplerAndCudaPtq1Proof)

(.def SmpBatchSamplerAndCudaPtq1Proof
  identity: 'smp-batch-sampler-and-cuda-ptq1
  tags: '(kontinuum
          kontinuum.layer.proof
          kontinuum.assurance.formal-quint
          kontinuum.cap.smp-batch-sampler-and-cuda-ptq1)
  core:
  (.o admissions: (.o)
      scope-contract: SmpBatchSamplerAndCudaPtq1ProofScopeType
      exports:
      (.o descriptor: impl.SmpBatchSamplerAndCudaPtq1Descriptor))
  features: (.o))
