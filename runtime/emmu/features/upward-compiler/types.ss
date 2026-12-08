;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Feature Contract for `(emmu +upward-compiler)` (ADR-0191).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuUpwardCompilerFeatureContract)

(define-type (EmmuUpwardCompilerFeatureContract @ Type.)
  identity: 'emmu/upward-compiler-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'upward-compiler)
         (let ((ex (.ref x 'upward-compiler)))
           (and (object? ex)
                (eq? (.ref ex 'feature) 'upward-compiler)
                (object? (.ref ex 'compiler-mixin))
                (exact-integer? (.ref ex 'probation-hits-required)))))))
