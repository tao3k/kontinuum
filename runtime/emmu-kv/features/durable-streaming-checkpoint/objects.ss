;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +durable-streaming-checkpoint)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint)

(export EmmuDurableStreamingCheckpointExports
        EnableEmmuDurableStreamingCheckpoint)

(def EmmuDurableStreamingCheckpointExports
  (.o (feature := 'durable-streaming-checkpoint)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/durable-streaming-checkpoint/interface)
      (durable-streaming-checkpoint-caps := durable-streaming-checkpoint-caps)
      (emmu-has-durable-streaming-checkpoint? := emmu-has-durable-streaming-checkpoint?)
      (compute-dsc-geometry-digest := compute-dsc-geometry-digest)
      (compute-dsc-session-key-hash := compute-dsc-session-key-hash)
      (seal-durable-checkpoint-record := seal-durable-checkpoint-record)
      (make-durable-checkpoint-store := make-durable-checkpoint-store)
      (persist-durable-checkpoint! := persist-durable-checkpoint!)
      (recover-durable-checkpoint! := recover-durable-checkpoint!)
      (start-durable-streaming-wave! := start-durable-streaming-wave!)
      (resume-durable-streaming-wave! := resume-durable-streaming-wave!)
      (rehydrate-durable-checkpoint-dir! := rehydrate-durable-checkpoint-dir!)
      (durable-checkpoint-store-telemetry := durable-checkpoint-store-telemetry)))

(def (EnableEmmuDurableStreamingCheckpoint (inherited :~ object?))
  (.o (:: self inherited)
      (durable-streaming-checkpoint := EmmuDurableStreamingCheckpointExports)))
