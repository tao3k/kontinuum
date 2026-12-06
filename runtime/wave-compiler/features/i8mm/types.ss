;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(wave-compiler +i8mm)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export WaveCompilerI8mmFeatureContract)

(define-type (WaveCompilerI8mmFeatureContract @ Type.)
  identity: 'wave-compiler/i8mm-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'i8mm)
                    (object? (.ref scope 'i8mm))
                    (eq? (.ref (.ref scope 'i8mm) 'feature) 'i8mm))))
