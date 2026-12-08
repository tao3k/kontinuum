;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(tile-schedule +csr-dag-analyzer)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" TileScheduleCsrDagAnalyzerFeatureContract)
        (only-in "./objects.ss" EnableTileScheduleCsrDagAnalyzer))

(export Feature)

(.def Feature
  requires: '(tile-schedule/roofline-tile-engine)
  implied-modules: '()
  refine: EnableTileScheduleCsrDagAnalyzer
  contract: TileScheduleCsrDagAnalyzerFeatureContract)
