;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(inference-engine +execution-policy)`.
;;; Exposes the single authoritative Runtime Inference Engine execution and
;;; policy plane built natively on Gerbil `:std/sync` with zero raw mutexes.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/inference-engine/execution-policy
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/plan-policy
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer)

(export InferenceExecutionPolicyExports
        EnableInferenceExecutionPolicy)

(def InferenceExecutionPolicyExports
  (.o (feature := 'inference-engine-single-authority-execution-policy)
      (implementation := 'inference-engine-native-sync-execution-policy)
      (library := 'tao3k/kontinuum/runtime/inference-engine/features/execution-policy/interface)
      (execution-coordinator := InferenceExecutionCoordinator.)
      (require-zero-ulp := inference-policy-require-zero-ulp)
      (select-kernel := inference-policy-select-kernel)
      (policy-snapshot := inference-policy-snapshot)
      (execute-pinned! := inference-coordinator-execute-pinned!)
      (submit-verified! := inference-coordinator-submit-verified!)
      (await-verified! := inference-coordinator-await-verified!)
      (hotswap-verified! := inference-coordinator-hotswap-verified!)
      (promote-pso! := inference-coordinator-promote-pso!)
      (snapshot := inference-coordinator-snapshot)
      (wbt-active-get := wbt-active-get)
      (wbt-validate? := wbt-validate?)
      (wbt-install-u8! := wbt-install-u8!)
      (wbt-reset! := wbt-reset!)
      (kdt-active-select := kdt-active-select)
      (kdt-validate? := kdt-validate?)
      (kdt-install-u32! := kdt-install-u32!)
      (kdt-reset! := kdt-reset!)
      (dag-desc-validate? := dag-desc-validate?)
      (plan-program-validate? := plan-program-validate?)
      (metal-pso-generation := metal-pso-generation)
      (metal-pso-rollback-epoch := metal-pso-rollback-epoch)
      (metal-promoted-pso-count := metal-promoted-pso-count)
      (metal-rollback-psos! := metal-rollback-psos!)
      (metal-commit-certified-pso-for-epoch! := metal-commit-certified-pso-for-epoch!)
      (metal-generated-shader-digest := metal-generated-shader-digest)
      (tok-load := tok-load)
      (tok-destroy! := tok-destroy!)
      (tok-cache-refcount := tok-cache-refcount)))

(def (EnableInferenceExecutionPolicy (inherited :~ object?))
  (.o (:: self inherited)
      (execution-policy := InferenceExecutionPolicyExports)))
