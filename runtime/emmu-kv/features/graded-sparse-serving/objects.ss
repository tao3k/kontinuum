;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +graded-sparse-serving)` (ADR-0115).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/graded-sparse-serving)

(export EmmuGradedSparseServingExports
        EnableEmmuGradedSparseServing)

(def EmmuGradedSparseServingExports
  (.o (feature := 'graded-sparse-serving)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/graded-sparse-serving/interface)
      (graded-sparse-serving-caps := graded-sparse-serving-caps)
      (emmu-has-graded-sparse-serving? := emmu-has-graded-sparse-serving?)
      (make-graded-sparse-serving-policy := make-graded-sparse-serving-policy)
      (make-online-ema-telemetry-state := make-online-ema-telemetry-state)
      (ema-update-us := ema-update-us)
      (update-online-ema-telemetry! := update-online-ema-telemetry!)
      (adapt-cegar-margin! := adapt-cegar-margin!)
      (plan-13lever-graded-sparse-wave := plan-13lever-graded-sparse-wave)
      (select-calibrated-ema-dispatch := select-calibrated-ema-dispatch)
      (execute-13lever-graded-sparse-ring! := execute-13lever-graded-sparse-ring!)
      (execute-self-calibrating-13lever-e2e-wave! := execute-self-calibrating-13lever-e2e-wave!)))

(def (EnableEmmuGradedSparseServing (inherited :~ object?))
  (.o (:: self inherited)
      (graded-sparse-serving := EmmuGradedSparseServingExports)))
