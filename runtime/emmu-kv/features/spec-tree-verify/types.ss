;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +spec-tree-verify)` (ADR-0106).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuSpecTreeVerifyFeatureContract)

(define-type (EmmuSpecTreeVerifyFeatureContract @ Type.)
  identity: 'emmu/spec-tree-verify-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'spec-tree-verify)
                    (object? (.ref scope 'spec-tree-verify))
                    (eq? (.ref (.ref scope 'spec-tree-verify) 'feature) 'spec-tree-verify))))
