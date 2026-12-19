;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +unified-end-to-end-wave)` (ADR-0113).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuUnifiedEndToEndWaveFeatureContract)

(define-type (EmmuUnifiedEndToEndWaveFeatureContract @ Type.)
  identity: 'emmu/unified-end-to-end-wave-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'unified-end-to-end-wave)
                    (object? (.ref scope 'unified-end-to-end-wave))
                    (eq? (.ref (.ref scope 'unified-end-to-end-wave) 'feature)
                         'unified-end-to-end-wave))))
