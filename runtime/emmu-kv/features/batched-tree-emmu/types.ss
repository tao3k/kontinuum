;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +batched-tree-emmu)` (ADR-0108).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuBatchedTreeFeatureContract)

(define-type (EmmuBatchedTreeFeatureContract @ Type.)
  identity: 'emmu/batched-tree-emmu-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'batched-tree-emmu)
                    (object? (.ref scope 'batched-tree-emmu))
                    (eq? (.ref (.ref scope 'batched-tree-emmu) 'feature) 'batched-tree-emmu))))
