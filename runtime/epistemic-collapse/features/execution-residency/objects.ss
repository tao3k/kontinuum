;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +execution-residency)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/contracts/execution-platform-port-capability
        :tao3k/kontinuum/std/lease/execution-residency-governor
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/continuation-batch)

(export DecodeExecutionResidencyExports
        EnableDecodeExecutionResidency)

(def DecodeExecutionResidencyExports
  (.o (feature := 'decode-execution-residency)
      (implementation := 'multi-platform-decode-residency-governor)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/execution-residency/interface)
      (governor := ExecutionResidencyGovernorProto.)
      (platform-base := ExecutionPlatformBase.)
      (active-platform := active-execution-platform)
      (set-active-platform! := set-active-execution-platform!)
      (decode-wave-admit? := exec-residency-current-decode-wave-admit?)
      (decode-gamma := exec-residency-current-decode-gamma)
      (prewarm-admit? := exec-residency-current-prewarm-admit?)
      (decode-run! := decode-engine-run!)
      (decode-reset! := decode-engine-reset!)
      (actuator-run-step! := gpu-prog-run-step!)
      (actuator-prewarm! := gpu-prog-prewarm-dyadic-waves!)
      (batch-scheduler := BatchContinuationScheduler.)
      (telemetry := execution-residency-telemetry-snapshot)))

(def (EnableDecodeExecutionResidency (inherited :~ object?))
  (.o (:: self inherited)
      (execution-residency := DecodeExecutionResidencyExports)))
