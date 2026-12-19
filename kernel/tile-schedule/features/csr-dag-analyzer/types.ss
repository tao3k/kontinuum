;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature POO Contract for `(tile-schedule +csr-dag-analyzer)`.

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export TileScheduleCsrDagAnalyzerFeatureContract)

(define-type (TileScheduleCsrDagAnalyzerFeatureContract @ Type.)
  identity: 'tile-schedule/csr-dag-analyzer-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'csr-dag-analyzer)
                    (let ((feat (.ref scope 'csr-dag-analyzer)))
                      (and (object? feat)
                           (eq? (.ref feat 'feature) 'csr-dag-analyzer)
                           (eq? (.ref feat 'implementation) 'csr-tarjan-scc-critical-path-and-dirty-cone)
                           (object? (.ref feat 'analyzer)))))))
