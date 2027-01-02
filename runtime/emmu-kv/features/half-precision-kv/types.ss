;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +half-precision-kv)` (ADR-0101).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuHalfPrecisionKvFeatureContract)

(define-type (EmmuHalfPrecisionKvFeatureContract @ Type.)
  identity: 'emmu/half-precision-kv-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'half-precision-kv)
                    (object? (.ref scope 'half-precision-kv))
                    (eq? (.ref (.ref scope 'half-precision-kv) 'feature) 'half-precision-kv))))
