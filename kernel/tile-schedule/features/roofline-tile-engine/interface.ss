;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(tile-schedule +roofline-tile-engine)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" TileScheduleRooflineEngineFeatureContract)
        (only-in "./objects.ss" EnableTileScheduleRooflineEngine))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableTileScheduleRooflineEngine
  contract: TileScheduleRooflineEngineFeatureContract)
