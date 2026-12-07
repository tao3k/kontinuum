;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +unified-end2end-wave)` (ADR-0113).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuUnifiedEnd2EndWaveFeatureContract)

(define-type (EmmuUnifiedEnd2EndWaveFeatureContract @ Type.)
  identity: 'emmu/unified-end2end-wave-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'unified-end2end-wave)
                    (object? (.ref scope 'unified-end2end-wave))
                    (eq? (.ref (.ref scope 'unified-end2end-wave) 'feature)
                         'unified-end2end-wave))))
