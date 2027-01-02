;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(continuation +effect-handlers)`.

(import (only-in :clan/poo/object .o object?)
        "./handlers.ss"
        "./adapter.ss")

(export ContinuationEffectHandlersExports
        EnableContinuationEffectHandlers)

(def ContinuationEffectHandlersExports
  (.o (feature := 'continuation-effect-handlers)
      (implementation := 'continuation-delimited-algebraic-effect-handlers-and-syntax)
      (library := 'tao3k/kontinuum/runtime/continuation/features/effect-handlers/interface)
      (effect-handlers-iface := (make-effect-handlers-iface))
      (EffectHandlersTelemetryCollector. := EffectHandlersTelemetryCollector.)
      (make-effect-handler-table := make-effect-handler-table)
      (extend-effect-handler-table := extend-effect-handler-table)
      (effect-handler-installed? := effect-handler-installed?)
      (with-effect-handlers := with-effect-handlers)
      (with-effect-handlers/kind := with-effect-handlers/kind)
      (perform! := perform!)
      (try-perform! := try-perform!)
      (effect-handler-metrics := effect-handler-metrics)
      (reset-effect-handler-metrics! := reset-effect-handler-metrics!)))

(def (EnableContinuationEffectHandlers (inherited :~ object?))
  (.o (:: self inherited)
      (effect-handlers := ContinuationEffectHandlersExports)))
