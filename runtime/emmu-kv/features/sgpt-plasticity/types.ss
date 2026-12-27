;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Feature Contract for `(emmu +sgpt-plasticity)`.

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuSgptPlasticityFeatureContract)

(define-type (EmmuSgptPlasticityFeatureContract @ Type.)
  identity: 'emmu/sgpt-plasticity-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'sgpt-plasticity)
         (let ((ex (.ref x 'sgpt-plasticity)))
           (and (object? ex)
                (eq? (.ref ex 'feature) 'sgpt-plasticity)
                (object? (.ref ex 'page-table-proto))
                (object? (.ref ex 'plasticity-proto))
                (procedure? (.ref ex 'create-runtime))
                (procedure? (.ref ex 'resolve-or-short-circuit!))
                (procedure? (.ref ex 'consolidate-cone!))
                (procedure? (.ref ex 'metrics)))))))
