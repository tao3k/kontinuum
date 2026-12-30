;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(wave-compiler +heterogeneous-glu)` (ADR-0097).

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature
        (import: "./types.ss")
        (import: "./objects.ss"))

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableWaveCompilerHeterogeneousGlu
  contract: WaveCompilerHeterogeneousGluFeatureContract)
