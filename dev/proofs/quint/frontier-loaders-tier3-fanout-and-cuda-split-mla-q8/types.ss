;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .get)
        (only-in :clan/poo/type define-type Type.)
        (only-in "../../funflow/formal-contract/types.ss"
                 make-formal-proof-scope-type))
(export FrontierLoadersTier3FanoutAndCudaSplitMlaQ8DescriptorType
        FrontierLoadersTier3FanoutAndCudaSplitMlaQ8ProofScopeType)

(define-type (FrontierLoadersTier3FanoutAndCudaSplitMlaQ8DescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'frontier-loaders-tier3-fanout-and-cuda-split-mla-q8)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type FrontierLoadersTier3FanoutAndCudaSplitMlaQ8ProofScopeType
  (make-formal-proof-scope-type
    'frontier-loaders-tier3-fanout-and-cuda-split-mla-q8/scope
    FrontierLoadersTier3FanoutAndCudaSplitMlaQ8DescriptorType))
