;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(wave-compiler +i8mm)` (ADR-0097).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler)

(export WaveCompilerI8mmExports
        EnableWaveCompilerI8mm)

(def WaveCompilerI8mmExports
  (.o (feature := 'i8mm)
      (library := 'tao3k/kontinuum/runtime/wave-compiler/features/i8mm/interface)
      (compile-gemm-dispatch-plan := compile-gemm-dispatch-plan)
      (compile-moe-wave-plan := compile-moe-wave-plan)
      (execute-gemm-plan-smp! := execute-gemm-plan-smp!)))

(def (EnableWaveCompilerI8mm (inherited :~ object?))
  (.o (:: self inherited)
      (i8mm := WaveCompilerI8mmExports)))
