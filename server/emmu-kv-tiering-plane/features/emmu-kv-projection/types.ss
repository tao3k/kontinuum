;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: tao3k/kontinuum/server/emmu-kv-tiering-plane/features/emmu-kv-projection/types
;;; Feature:   ServerEmmuKvProjection

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type Type. define-type))
(export FeatureContract)

(define-type (FeatureContract @ Type.)
  identity: 'emmu-kv-tiering-plane/emmu-kv-projection-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'emmu-kv-projection)
                    (object? (.ref scope 'emmu-kv-projection))
                    (eq? (.ref (.ref scope 'emmu-kv-projection) 'kv-authority) 'emmu-kv))))
