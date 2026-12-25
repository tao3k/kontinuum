;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(wave-compiler +gdn-chunk)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export WaveCompilerGdnChunkFeatureContract)

(define-type (WaveCompilerGdnChunkFeatureContract @ Type.)
  identity: 'wave-compiler/gdn-chunk-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'gdn-chunk)
                    (object? (.ref scope 'gdn-chunk))
                    (eq? (.ref (.ref scope 'gdn-chunk) 'feature) 'gdn-chunk))))
