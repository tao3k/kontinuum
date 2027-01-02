;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +mixed-kv-tier)` (ADR-0103).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuMixedKvTierFeatureContract)

(define-type (EmmuMixedKvTierFeatureContract @ Type.)
  identity: 'emmu/mixed-kv-tier-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'mixed-kv-tier)
                    (object? (.ref scope 'mixed-kv-tier))
                    (eq? (.ref (.ref scope 'mixed-kv-tier) 'feature) 'mixed-kv-tier))))
