;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +strat-gdn)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuStratGdnFeatureContract)

(define-type (EmmuStratGdnFeatureContract @ Type.)
  identity: 'emmu/strat-gdn-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'strat-gdn)
                    (object? (.ref scope 'strat-gdn))
                    (eq? (.ref (.ref scope 'strat-gdn) 'feature) 'strat-gdn))))
