;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +unified-end2end-wave)` (ADR-0113).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuUnifiedEnd2EndWaveFeatureContract)
        (only-in "./objects.ss" EnableEmmuUnifiedEnd2EndWave))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuUnifiedEnd2EndWave
  contract: EmmuUnifiedEnd2EndWaveFeatureContract)
