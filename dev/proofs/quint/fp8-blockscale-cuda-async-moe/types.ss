;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export Fp8BlockscaleCudaAsyncMoeDescriptorType
        Fp8BlockscaleCudaAsyncMoeProofScopeType)

(define-type (Fp8BlockscaleCudaAsyncMoeDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'fp8-blockscale-cuda-async-moe)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type Fp8BlockscaleCudaAsyncMoeProofScopeType
  (.cc (Record descriptor: [Fp8BlockscaleCudaAsyncMoeDescriptorType])
       identity: 'fp8-blockscale-cuda-async-moe/scope
       sealed: #t))
