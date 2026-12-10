;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Feature Contract for `(emmu +residual-state)` (ADR-0191).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuResidualStateFeatureContract)

(define-type (EmmuResidualStateFeatureContract @ Type.)
  identity: 'emmu/residual-state-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'residual-state)
         (let ((ex (.ref x 'residual-state)))
           (and (object? ex)
                (eq? (.ref ex 'feature) 'residual-state)
                (object? (.ref ex 'residual-mixin)))))))
