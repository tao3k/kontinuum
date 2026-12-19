;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(tile-schedule +pareto-tile-engine)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" TileScheduleParetoEngineFeatureContract)
        (only-in "./objects.ss" EnableTileScheduleParetoEngine))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableTileScheduleParetoEngine
  contract: TileScheduleParetoEngineFeatureContract)
