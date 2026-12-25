;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export HybridSsmFp8CudaTimelineDescriptorType
        HybridSsmFp8CudaTimelineProofScopeType)

(define-type (HybridSsmFp8CudaTimelineDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'hybrid-ssm-fp8-cuda-timeline)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type HybridSsmFp8CudaTimelineProofScopeType
  (.cc (Record descriptor: [HybridSsmFp8CudaTimelineDescriptorType])
       identity: 'hybrid-ssm-fp8-cuda-timeline/scope
       sealed: #t))
