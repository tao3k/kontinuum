;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +async-overlap)` (ADR-0104).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuAsyncOverlapFeatureContract)

(define-type (EmmuAsyncOverlapFeatureContract @ Type.)
  identity: 'emmu/async-overlap-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'async-overlap)
                    (object? (.ref scope 'async-overlap))
                    (eq? (.ref (.ref scope 'async-overlap) 'feature) 'async-overlap))))
