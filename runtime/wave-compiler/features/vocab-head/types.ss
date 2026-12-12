;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(wave-compiler +vocab-head)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export WaveCompilerVocabHeadFeatureContract)

(define-type (WaveCompilerVocabHeadFeatureContract @ Type.)
  identity: 'wave-compiler/vocab-head-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'vocab-head)
                    (object? (.ref scope 'vocab-head))
                    (eq? (.ref (.ref scope 'vocab-head) 'feature) 'vocab-head))))
