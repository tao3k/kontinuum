;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc .get)
        (only-in :clan/poo/type define-type Type. Record))
(export CostGatedPrefetchLongCtxDescriptorType
        CostGatedPrefetchLongCtxProofScopeType)

(define-type (CostGatedPrefetchLongCtxDescriptorType @ Type.)
  .element?: (lambda (v)
               (and (not (not v))
                    (eq? (.get v model-id) 'cost-gated-prefetch-longctx)
                    (string? (.get v spec-file))
                    (string? (.get v adversarial-file))
                    (list? (.get v invariants)))))

(define-type CostGatedPrefetchLongCtxProofScopeType
  (.cc (Record descriptor: [CostGatedPrefetchLongCtxDescriptorType])
       identity: 'cost-gated-prefetch-longctx/scope
       sealed: #t))
