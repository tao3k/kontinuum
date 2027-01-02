;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +pipeline)` (ADR-0097).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/pipeline-compiler)

(export EmmuPipelineExports
        EnableEmmuPipeline)

(def EmmuPipelineExports
  (.o (feature := 'pipeline)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/pipeline/interface)
      (compile-emmu-fused-pipeline-plan := compile-emmu-fused-pipeline-plan)
      (execute-emmu-fused-pipeline-fanout! := execute-emmu-fused-pipeline-fanout!)
      (compile-emmu-dual-engine-overlap-plan := compile-emmu-dual-engine-overlap-plan)
      (execute-emmu-overlap-wave-fanout! := execute-emmu-overlap-wave-fanout!)))

(def (EnableEmmuPipeline (inherited :~ object?))
  (.o (:: self inherited)
      (pipeline := EmmuPipelineExports)))
