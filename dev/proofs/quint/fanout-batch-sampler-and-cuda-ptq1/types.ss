;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export FanoutBatchSamplerAndCudaPtq1DescriptorType
        FanoutBatchSamplerAndCudaPtq1ProofScopeType)

(define-type (FanoutBatchSamplerAndCudaPtq1DescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'fanout-batch-sampler-and-cuda-ptq1)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type FanoutBatchSamplerAndCudaPtq1ProofScopeType
  (.cc (Record descriptor: [FanoutBatchSamplerAndCudaPtq1DescriptorType])
       identity: 'fanout-batch-sampler-and-cuda-ptq1/scope
       sealed: #t))
