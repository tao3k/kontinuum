;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature contract for `(emmu +pipeline)` (ADR-0097).

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export EmmuPipelineFeatureContract)

(define-type (EmmuPipelineFeatureContract @ Type.)
  identity: 'emmu/pipeline-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'pipeline)
                    (object? (.ref scope 'pipeline))
                    (eq? (.ref (.ref scope 'pipeline) 'feature) 'pipeline))))
