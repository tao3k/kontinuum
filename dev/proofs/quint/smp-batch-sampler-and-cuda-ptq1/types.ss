;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export SmpBatchSamplerAndCudaPtq1DescriptorType
        SmpBatchSamplerAndCudaPtq1ProofScopeType)

(define-type (SmpBatchSamplerAndCudaPtq1DescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'smp-batch-sampler-and-cuda-ptq1)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type SmpBatchSamplerAndCudaPtq1ProofScopeType
  (.cc (Record descriptor: [SmpBatchSamplerAndCudaPtq1DescriptorType])
       identity: 'smp-batch-sampler-and-cuda-ptq1/scope
       sealed: #t))
