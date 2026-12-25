;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export DirectAFastDecodeRingDescriptorType
        DirectAFastDecodeRingProofScopeType)

(define-type (DirectAFastDecodeRingDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'direct-a-and-fast-decode-ring)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type DirectAFastDecodeRingProofScopeType
  (.cc (Record descriptor: [DirectAFastDecodeRingDescriptorType])
       identity: 'direct-a-and-fast-decode-ring/scope
       sealed: #t))
