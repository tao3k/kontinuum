;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(inference-engine +execution-residency)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/residency/features/execution-residency/platforms
        :tao3k/kontinuum/runtime/residency/features/execution-residency/governor
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/plan-policy)

(export InferenceExecutionResidencyExports
        EnableInferenceExecutionResidency)

(def InferenceExecutionResidencyExports
  (.o (feature := 'inference-engine-execution-residency)
      (implementation := 'multi-platform-inference-residency-governor)
      (library := 'tao3k/kontinuum/runtime/inference-engine/features/execution-residency/interface)
      (governor := ExecutionResidencyGovernorProto.)
      (platform-max-batch := platform-max-batch-cap)
      (engine-batch-admit? := exec-residency-live-engine-batch-admit?)
      (batch-exec! := engine-batch-exec!)
      (batch-submit-async! := engine-batch-submit-async!)
      (batch-await! := engine-batch-await!)
      (reclaim-idle-gpu! := engine-reclaim-idle-gpu-mem!)
      (dag-desc-validate? := dag-desc-validate?)
      (telemetry := execution-residency-telemetry-snapshot)))

(def (EnableInferenceExecutionResidency (inherited :~ object?))
  (.o (:: self inherited)
      (execution-residency := InferenceExecutionResidencyExports)))
