;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +tiered-pyramid-ring)` (ADR-0111).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuTieredPyramidRingFeatureContract)

(define-type (EmmuTieredPyramidRingFeatureContract @ Type.)
  identity: 'emmu/tiered-pyramid-ring-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'tiered-pyramid-ring)
                    (object? (.ref scope 'tiered-pyramid-ring))
                    (eq? (.ref (.ref scope 'tiered-pyramid-ring) 'feature) 'tiered-pyramid-ring))))
