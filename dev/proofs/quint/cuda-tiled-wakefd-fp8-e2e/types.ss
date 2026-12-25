;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export CudaTiledWakeFdFp8E2eDescriptorType
        CudaTiledWakeFdFp8E2eProofScopeType)

(define-type (CudaTiledWakeFdFp8E2eDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'cuda-tiled-wakefd-fp8-e2e)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type CudaTiledWakeFdFp8E2eProofScopeType
  (.cc (Record descriptor: [CudaTiledWakeFdFp8E2eDescriptorType])
       identity: 'cuda-tiled-wakefd-fp8-e2e/scope
       sealed: #t))
