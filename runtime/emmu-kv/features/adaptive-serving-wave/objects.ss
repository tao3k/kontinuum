;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +adaptive-serving-wave)` (ADR-0114).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/adaptive-serving-wave)

(export EmmuAdaptiveServingWaveExports
        EnableEmmuAdaptiveServingWave)

(def EmmuAdaptiveServingWaveExports
  (.o (feature := 'adaptive-serving-wave)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/adaptive-serving-wave/interface)
      (make-adaptive-serving-governor-policy := make-adaptive-serving-governor-policy)
      (select-adaptive-head-dispatch-mode := select-adaptive-head-dispatch-mode)
      (plan-cegar-surgical-escalation := plan-cegar-surgical-escalation)
      (admit-adaptive-serving-wave? := admit-adaptive-serving-wave?)
      (execute-adaptive-closed-loop-cegar-wave! := execute-adaptive-closed-loop-cegar-wave!)
      (format-unified-wave-sse-frames := format-unified-wave-sse-frames)))

(def (EnableEmmuAdaptiveServingWave (inherited :~ object?))
  (.o (:: self inherited)
      (adaptive-serving-wave := EmmuAdaptiveServingWaveExports)))
