;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(wave-compiler +dynamic-pipeline)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline)

(export WaveCompilerDynamicPipelineExports
        EnableWaveCompilerDynamicPipeline)

(def WaveCompilerDynamicPipelineExports
  (.o (feature := 'dynamic-pipeline)
      (implementation := 'work-stealing-dynamic-wave-pipeline-executor)
      (library := 'tao3k/kontinuum/runtime/wave-compiler/features/dynamic-pipeline/interface)
      (create-cascade-worker-slab := create-cascade-worker-slab)
      (create-worker-slab-pool := create-worker-slab-pool)
      (dynamic-wave-execute-fanout! := dynamic-wave-execute-fanout!)
      (dynamic-wave-execute-async! := dynamic-wave-execute-async!)
      (dynamic-wave-await! := dynamic-wave-await!)))

(def (EnableWaveCompilerDynamicPipeline (inherited :~ object?))
  (.o (:: self inherited)
      (dynamic-pipeline := WaveCompilerDynamicPipelineExports)))
