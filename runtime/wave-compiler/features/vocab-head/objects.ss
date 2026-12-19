;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(wave-compiler +vocab-head)` (ADR-0097).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler)

(export WaveCompilerVocabHeadExports
        EnableWaveCompilerVocabHead)

(def WaveCompilerVocabHeadExports
  (.o (feature := 'vocab-head)
      (library := 'tao3k/kontinuum/runtime/wave-compiler/features/vocab-head/interface)
      (compile-vocab-wave-plan := compile-vocab-wave-plan)))

(def (EnableWaveCompilerVocabHead (inherited :~ object?))
  (.o (:: self inherited)
      (vocab-head := WaveCompilerVocabHeadExports)))
