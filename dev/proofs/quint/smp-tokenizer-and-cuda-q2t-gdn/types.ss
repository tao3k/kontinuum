;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export SmpTokenizerAndCudaQ2tGdnDescriptorType
        SmpTokenizerAndCudaQ2tGdnProofScopeType)

(define-type (SmpTokenizerAndCudaQ2tGdnDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'smp-tokenizer-and-cuda-q2t-gdn)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type SmpTokenizerAndCudaQ2tGdnProofScopeType
  (make-formal-proof-scope-type
    'smp-tokenizer-and-cuda-q2t-gdn/scope
    SmpTokenizerAndCudaQ2tGdnDescriptorType))
