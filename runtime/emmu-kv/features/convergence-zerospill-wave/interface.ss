;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +convergence-zerospill-wave)` (ADR-0112).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuConvergenceZeroSpillWaveFeatureContract)
        (only-in "./objects.ss" EnableEmmuConvergenceZeroSpillWave))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuConvergenceZeroSpillWave
  contract: EmmuConvergenceZeroSpillWaveFeatureContract)
