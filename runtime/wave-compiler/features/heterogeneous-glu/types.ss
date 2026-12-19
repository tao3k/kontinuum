;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(wave-compiler +heterogeneous-glu)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export WaveCompilerHeterogeneousGluFeatureContract)

(define-type (WaveCompilerHeterogeneousGluFeatureContract @ Type.)
  identity: 'wave-compiler/heterogeneous-glu-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'heterogeneous-glu)
                    (object? (.ref scope 'heterogeneous-glu))
                    (eq? (.ref (.ref scope 'heterogeneous-glu) 'feature) 'heterogeneous-glu))))
