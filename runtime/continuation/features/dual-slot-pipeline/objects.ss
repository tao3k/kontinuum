;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(continuation +dual-slot-pipeline)`.

(import (only-in :clan/poo/object .o object?)
        "./pipeline.ss")

(export ContinuationDualSlotPipelineExports
        EnableContinuationDualSlotPipeline)

(def ContinuationDualSlotPipelineExports
  (.o (feature := 'continuation-dual-slot-pipeline)
      (implementation := 'continuation-lockfree-packed-cas-dual-slot-async-pipeline)
      (library := 'tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/interface)
      (dual-slot-pipeline-iface := (make-dual-slot-pipeline-iface))
      (pipe-pack-word := pipe-pack-word)
      (pipe-word-state := pipe-word-state)
      (pipe-word-slot := pipe-word-slot)
      (pipe-word-epoch := pipe-word-epoch)
      (create-dual-slot-pipeline := create-dual-slot-pipeline)
      (dual-slot-pipeline-slot-state := dual-slot-pipeline-slot-state)
      (dual-slot-pipeline-epoch := dual-slot-pipeline-epoch)
      (dual-slot-pipeline-gpu-owner := dual-slot-pipeline-gpu-owner)
      (dual-slot-pipeline-closed? := dual-slot-pipeline-closed?)
      (dual-slot-pipeline-close! := dual-slot-pipeline-close!)
      (dual-slot-pipeline-telemetry := dual-slot-pipeline-telemetry)
      (start-dual-slot-actors! := start-dual-slot-actors!)
      (stop-dual-slot-actors! := stop-dual-slot-actors!)
      (dual-slot-run-overlapped-waves! := dual-slot-run-overlapped-waves!)))

(def (EnableContinuationDualSlotPipeline (inherited :~ object?))
  (.o (:: self inherited)
      (dual-slot-pipeline := ContinuationDualSlotPipelineExports)))
