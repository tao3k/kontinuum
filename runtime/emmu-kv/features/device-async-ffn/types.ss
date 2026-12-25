;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +device-async-ffn)` (ADR-0107).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuMetalAsyncFfnFeatureContract)

(define-type (EmmuMetalAsyncFfnFeatureContract @ Type.)
  identity: 'emmu/device-async-ffn-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'device-async-ffn)
                    (object? (.ref scope 'device-async-ffn))
                    (eq? (.ref (.ref scope 'device-async-ffn) 'feature) 'device-async-ffn))))
