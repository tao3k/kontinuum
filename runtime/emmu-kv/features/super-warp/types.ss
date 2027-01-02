;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +super-warp)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuSuperWarpFeatureContract)

(define-type (EmmuSuperWarpFeatureContract @ Type.)
  identity: 'emmu/super-warp-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'super-warp)
                    (object? (.ref scope 'super-warp))
                    (eq? (.ref (.ref scope 'super-warp) 'feature) 'super-warp))))
