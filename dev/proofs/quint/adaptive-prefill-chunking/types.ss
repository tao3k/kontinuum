;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export AdaptivePrefillChunkingDescriptorType
        AdaptivePrefillChunkingProofScopeType)

(define-type (AdaptivePrefillChunkingDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'adaptive-prefill-chunking)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type AdaptivePrefillChunkingProofScopeType
  (.cc (Record descriptor: [AdaptivePrefillChunkingDescriptorType])
       identity: 'adaptive-prefill-chunking/scope
       sealed: #t))
