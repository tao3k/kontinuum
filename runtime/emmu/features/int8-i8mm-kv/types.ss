;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +int8-i8mm-kv)` (ADR-0102).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuInt8I8mmKvFeatureContract)

(define-type (EmmuInt8I8mmKvFeatureContract @ Type.)
  identity: 'emmu/int8-i8mm-kv-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'int8-i8mm-kv)
                    (object? (.ref scope 'int8-i8mm-kv))
                    (eq? (.ref (.ref scope 'int8-i8mm-kv) 'feature) 'int8-i8mm-kv))))
