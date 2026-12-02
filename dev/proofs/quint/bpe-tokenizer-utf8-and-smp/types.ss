;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export BpeTokenizerUtf8AndSmpDescriptorType
        BpeTokenizerUtf8AndSmpProofScopeType)

(define-type (BpeTokenizerUtf8AndSmpDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'bpe-tokenizer-utf8-and-smp)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type BpeTokenizerUtf8AndSmpProofScopeType
  (make-formal-proof-scope-type
    'bpe-tokenizer-utf8-and-smp/scope
    BpeTokenizerUtf8AndSmpDescriptorType))
