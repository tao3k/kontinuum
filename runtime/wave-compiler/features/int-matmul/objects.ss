;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(wave-compiler +int-matmul)` (ADR-0097).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler)

(export WaveCompilerIntMatmulExports
        EnableWaveCompilerIntMatmul)

(def WaveCompilerIntMatmulExports
  (.o (feature := 'int-matmul)
      (library := 'tao3k/kontinuum/runtime/wave-compiler/features/int-matmul/interface)
      (compile-gemm-dispatch-plan := compile-gemm-dispatch-plan)
      (compile-moe-wave-plan := compile-moe-wave-plan)
      (execute-gemm-plan-fanout! := execute-gemm-plan-fanout!)))

(def (EnableWaveCompilerIntMatmul (inherited :~ object?))
  (.o (:: self inherited)
      (int-matmul := WaveCompilerIntMatmulExports)))
