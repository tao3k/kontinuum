;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature POO Contract for `(tile-schedule +pareto-tile-engine)`.

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export TileScheduleParetoEngineFeatureContract)

(define-type (TileScheduleParetoEngineFeatureContract @ Type.)
  identity: 'tile-schedule/pareto-tile-engine-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'pareto-tile-engine)
                    (let ((feat (.ref scope 'pareto-tile-engine)))
                      (and (object? feat)
                           (eq? (.ref feat 'feature) 'pareto-tile-engine)
                           (eq? (.ref feat 'implementation) 'pareto-sram-occupancy-dispatch-solver)
                           (object? (.ref feat 'engine)))))))
