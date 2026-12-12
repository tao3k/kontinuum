;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(wave-compiler +mixed-quant)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export WaveCompilerMixedQuantFeatureContract)

(define-type (WaveCompilerMixedQuantFeatureContract @ Type.)
  identity: 'wave-compiler/mixed-quant-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'mixed-quant)
                    (object? (.ref scope 'mixed-quant))
                    (eq? (.ref (.ref scope 'mixed-quant) 'feature) 'mixed-quant))))
