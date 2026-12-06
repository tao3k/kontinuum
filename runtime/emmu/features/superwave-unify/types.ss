;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +superwave-unify)` (ADR-0109).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuSuperwaveUnifyFeatureContract)

(define-type (EmmuSuperwaveUnifyFeatureContract @ Type.)
  identity: 'emmu/superwave-unify-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'superwave-unify)
                    (object? (.ref scope 'superwave-unify))
                    (eq? (.ref (.ref scope 'superwave-unify) 'feature) 'superwave-unify))))
