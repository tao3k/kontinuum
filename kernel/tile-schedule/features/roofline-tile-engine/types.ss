;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature POO Contract for `(tile-schedule +roofline-tile-engine)`.

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type define-type Type.))

(export TileScheduleRooflineEngineFeatureContract)

(define-type (TileScheduleRooflineEngineFeatureContract @ Type.)
  identity: 'tile-schedule/roofline-tile-engine-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'roofline-tile-engine)
                    (let ((feat (.ref scope 'roofline-tile-engine)))
                      (and (object? feat)
                           (eq? (.ref feat 'feature) 'roofline-tile-engine)
                           (eq? (.ref feat 'implementation) 'pareto-roofline-sram-occupancy-solver)
                           (object? (.ref feat 'engine)))))))
