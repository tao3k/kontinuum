;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO Feature Contract for `(emmu +fault-elevator)` (ADR-0191).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuFaultElevatorFeatureContract)

(define-type (EmmuFaultElevatorFeatureContract @ Type.)
  identity: 'emmu/fault-elevator-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'fault-elevator)
         (let ((ex (.ref x 'fault-elevator)))
           (and (object? ex)
                (eq? (.ref ex 'feature) 'fault-elevator)
                (object? (.ref ex 'elevator-mixin))
                (object? (.ref ex 'short-circuit-emmu)))))))
