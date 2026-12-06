;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +fp16-kv)` (ADR-0101).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuFp16KvFeatureContract)

(define-type (EmmuFp16KvFeatureContract @ Type.)
  identity: 'emmu/fp16-kv-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'fp16-kv)
                    (object? (.ref scope 'fp16-kv))
                    (eq? (.ref (.ref scope 'fp16-kv) 'feature) 'fp16-kv))))
