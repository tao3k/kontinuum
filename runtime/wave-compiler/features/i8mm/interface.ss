;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(wave-compiler +i8mm)` (ADR-0097).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" WaveCompilerI8mmFeatureContract)
        (only-in "./objects.ss" EnableWaveCompilerI8mm))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableWaveCompilerI8mm
  contract: WaveCompilerI8mmFeatureContract)
