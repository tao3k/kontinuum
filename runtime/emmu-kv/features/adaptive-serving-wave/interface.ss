;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +adaptive-serving-wave)` (ADR-0114).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuAdaptiveServingWaveFeatureContract)
        (only-in "./objects.ss" EnableEmmuAdaptiveServingWave))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuAdaptiveServingWave
  contract: EmmuAdaptiveServingWaveFeatureContract)
