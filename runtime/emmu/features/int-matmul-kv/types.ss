;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +int-matmul-kv)` (ADR-0102).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuIntMatmulKvFeatureContract)

(define-type (EmmuIntMatmulKvFeatureContract @ Type.)
  identity: 'emmu/int-matmul-kv-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'int-matmul-kv)
                    (object? (.ref scope 'int-matmul-kv))
                    (eq? (.ref (.ref scope 'int-matmul-kv) 'feature) 'int-matmul-kv))))
