;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(wave-compiler +gdn-chunk)` (ADR-0097).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler)

(export WaveCompilerGdnChunkExports
        EnableWaveCompilerGdnChunk)

(def WaveCompilerGdnChunkExports
  (.o (feature := 'gdn-chunk)
      (library := 'tao3k/kontinuum/runtime/wave-compiler/features/gdn-chunk/interface)
      (compile-gdn-chunk-wave-plan := compile-gdn-chunk-wave-plan)
      (execute-gdn-wy-eval-fanout! := execute-gdn-wy-eval-fanout!)
      (execute-gdn-wy-commit-prefix-fanout! := execute-gdn-wy-commit-prefix-fanout!)
      (execute-gdn-wy-fused-fanout! := execute-gdn-wy-fused-fanout!)))

(def (EnableWaveCompilerGdnChunk (inherited :~ object?))
  (.o (:: self inherited)
      (gdn-chunk := WaveCompilerGdnChunkExports)))
