;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +convergence-zerospill-wave)` (ADR-0112).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuConvergenceZeroSpillWaveFeatureContract)

(define-type (EmmuConvergenceZeroSpillWaveFeatureContract @ Type.)
  identity: 'emmu/convergence-zerospill-wave-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'convergence-zerospill-wave)
                    (object? (.ref scope 'convergence-zerospill-wave))
                    (eq? (.ref (.ref scope 'convergence-zerospill-wave) 'feature)
                         'convergence-zerospill-wave))))
