;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(wave-compiler +heterogeneous-glu)` (ADR-0097).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph)

(export WaveCompilerHeterogeneousGluExports
        EnableWaveCompilerHeterogeneousGlu)

(def WaveCompilerHeterogeneousGluExports
  (.o (feature := 'heterogeneous-glu)
      (library := 'tao3k/kontinuum/runtime/wave-compiler/features/heterogeneous-glu/interface)
      (compile-heterogeneous-split-plan/runtime := compile-heterogeneous-split-plan/runtime)))

(def (EnableWaveCompilerHeterogeneousGlu (inherited :~ object?))
  (.o (:: self inherited)
      (heterogeneous-glu := WaveCompilerHeterogeneousGluExports)))
