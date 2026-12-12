;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +merkle-hybrid)` (ADR-0105).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuMerkleHybridFeatureContract)

(define-type (EmmuMerkleHybridFeatureContract @ Type.)
  identity: 'emmu/merkle-hybrid-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'merkle-hybrid)
                    (object? (.ref scope 'merkle-hybrid))
                    (eq? (.ref (.ref scope 'merkle-hybrid) 'feature) 'merkle-hybrid))))
