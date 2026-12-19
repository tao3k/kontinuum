;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export DeclarativeFusionCudaParityDescriptorType
        DeclarativeFusionCudaParityProofScopeType)

(define-type (DeclarativeFusionCudaParityDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'declarative-fusion-cuda-parity)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type DeclarativeFusionCudaParityProofScopeType
  (.cc (Record descriptor: [DeclarativeFusionCudaParityDescriptorType])
       identity: 'declarative-fusion-cuda-parity/scope
       sealed: #t))
