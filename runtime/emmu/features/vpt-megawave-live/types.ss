;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +vpt-megawave-live)` (ADR-0110).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuVptMegawaveLiveFeatureContract)

(define-type (EmmuVptMegawaveLiveFeatureContract @ Type.)
  identity: 'emmu/vpt-megawave-live-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'vpt-megawave-live)
                    (object? (.ref scope 'vpt-megawave-live))
                    (eq? (.ref (.ref scope 'vpt-megawave-live) 'feature) 'vpt-megawave-live))))
