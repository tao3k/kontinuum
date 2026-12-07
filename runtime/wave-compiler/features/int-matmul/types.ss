;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(wave-compiler +int-matmul)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export WaveCompilerIntMatmulFeatureContract)

(define-type (WaveCompilerIntMatmulFeatureContract @ Type.)
  identity: 'wave-compiler/int-matmul-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'int-matmul)
                    (object? (.ref scope 'int-matmul))
                    (eq? (.ref (.ref scope 'int-matmul) 'feature) 'int-matmul))))
