;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +streaming-silicon-fabric)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric)

(export EmmuStreamingSiliconFabricExports
        EnableEmmuStreamingSiliconFabric)

(def EmmuStreamingSiliconFabricExports
  (.o (feature := 'streaming-silicon-fabric)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/streaming-silicon-fabric/interface)
      (streaming-silicon-fabric-caps := streaming-silicon-fabric-caps)
      (emmu-has-streaming-silicon-fabric? := emmu-has-streaming-silicon-fabric?)
      (estimate-dual-substrate-slot-bytes := estimate-dual-substrate-slot-bytes)
      (plan-streaming-segment-start := plan-streaming-segment-start)
      (plan-streaming-segment-resume := plan-streaming-segment-resume)
      (make-streaming-silicon-fabric-registry := make-streaming-silicon-fabric-registry)
      (encode-streaming-fabric-sse-frame := encode-streaming-fabric-sse-frame)
      (start-streaming-silicon-wave! := start-streaming-silicon-wave!)
      (resume-streaming-silicon-wave! := resume-streaming-silicon-wave!)
      (reap-streaming-silicon-sessions! := reap-streaming-silicon-sessions!)
      (streaming-silicon-fabric-telemetry := streaming-silicon-fabric-telemetry)))

(def (EnableEmmuStreamingSiliconFabric (inherited :~ object?))
  (.o (:: self inherited)
      (streaming-silicon-fabric := EmmuStreamingSiliconFabricExports)))
