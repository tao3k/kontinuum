;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +tiered-pyramid-ring)` (ADR-0111).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuTieredPyramidRingFeatureContract)
        (only-in "./objects.ss" EnableEmmuTieredPyramidRing))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuTieredPyramidRing
  contract: EmmuTieredPyramidRingFeatureContract)
