;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +super32)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuSuper32FeatureContract)

(define-type (EmmuSuper32FeatureContract @ Type.)
  identity: 'emmu/super32-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'super32)
                    (object? (.ref scope 'super32))
                    (eq? (.ref (.ref scope 'super32) 'feature) 'super32))))
