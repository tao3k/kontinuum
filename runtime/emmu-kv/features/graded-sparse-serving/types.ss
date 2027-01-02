;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +graded-sparse-serving)` (ADR-0115).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuGradedSparseServingFeatureContract)

(define-type (EmmuGradedSparseServingFeatureContract @ Type.)
  identity: 'emmu/graded-sparse-serving-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'graded-sparse-serving)
                    (object? (.ref scope 'graded-sparse-serving))
                    (eq? (.ref (.ref scope 'graded-sparse-serving) 'feature)
                         'graded-sparse-serving))))
