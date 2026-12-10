;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +adaptive-serving-wave)` (ADR-0114).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuAdaptiveServingWaveFeatureContract)

(define-type (EmmuAdaptiveServingWaveFeatureContract @ Type.)
  identity: 'emmu/adaptive-serving-wave-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'adaptive-serving-wave)
                    (object? (.ref scope 'adaptive-serving-wave))
                    (eq? (.ref (.ref scope 'adaptive-serving-wave) 'feature)
                         'adaptive-serving-wave))))
