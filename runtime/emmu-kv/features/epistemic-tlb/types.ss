;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Feature Contract for `(emmu +epistemic-tlb)` (ADR-0191).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuEpistemicTlbFeatureContract)

(define-type (EmmuEpistemicTlbFeatureContract @ Type.)
  identity: 'emmu/epistemic-tlb-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'epistemic-tlb)
         (let ((ex (.ref x 'epistemic-tlb)))
           (and (object? ex)
                (eq? (.ref ex 'feature) 'epistemic-tlb)
                (object? (.ref ex 'tlb-mixin))
                (object? (.ref ex 'l0-level))
                (object? (.ref ex 'l1-level))
                (object? (.ref ex 'l2-level))
                (procedure? (.ref ex 'make-eva))
                (procedure? (.ref ex 'make-slab)))))))
