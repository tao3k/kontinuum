;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +unified-end-to-end-wave)` (ADR-0113).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuUnifiedEndToEndWaveFeatureContract)
        (only-in "./objects.ss" EnableEmmuUnifiedEndToEndWave))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuUnifiedEndToEndWave
  contract: EmmuUnifiedEndToEndWaveFeatureContract)
