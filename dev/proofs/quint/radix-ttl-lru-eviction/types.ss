;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export RadixTtlLruEvictionDescriptorType
        RadixTtlLruEvictionProofScopeType)

(define-type (RadixTtlLruEvictionDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'radix-ttl-lru-eviction)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type RadixTtlLruEvictionProofScopeType
  (make-formal-proof-scope-type
    'radix-ttl-lru-eviction/scope
    RadixTtlLruEvictionDescriptorType))
