;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(wave-compiler +mixed-quant)` (ADR-0097).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/wave-compiler/mixed-quant-layer-graph)

(export WaveCompilerMixedQuantExports
        EnableWaveCompilerMixedQuant)

(def WaveCompilerMixedQuantExports
  (.o (feature := 'mixed-quant)
      (library := 'tao3k/kontinuum/runtime/wave-compiler/features/mixed-quant/interface)
      (compile-mixed-quant-ffn-block-plan := compile-mixed-quant-ffn-block-plan)))

(def (EnableWaveCompilerMixedQuant (inherited :~ object?))
  (.o (:: self inherited)
      (mixed-quant := WaveCompilerMixedQuantExports)))
