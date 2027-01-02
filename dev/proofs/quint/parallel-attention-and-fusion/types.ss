;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export ParallelAttentionAndFusionDescriptorType
        ParallelAttentionAndFusionProofScopeType)

(define-type (ParallelAttentionAndFusionDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'parallel-attention-and-fusion)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type ParallelAttentionAndFusionProofScopeType
  (.cc (Record descriptor: [ParallelAttentionAndFusionDescriptorType])
       identity: 'parallel-attention-and-fusion/scope
       sealed: #t))
