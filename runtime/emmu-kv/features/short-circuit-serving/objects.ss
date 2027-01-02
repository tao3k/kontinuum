;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +short-circuit-serving)`.

(import (only-in :clan/poo/object .o object?)
        "./boot-barrier.ss"
        "./engine.ss")

(export EmmuKvShortCircuitServingExports
        EnableEmmuKvShortCircuitServing)

(def EmmuKvShortCircuitServingExports
  (.o (feature := 'emmu-kv-short-circuit-serving)
      (implementation := 'emmu-kv-boot-barrier-and-short-circuit-serving-plane)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/interface)
      (boot-barrier-iface := (make-epistemic-boot-barrier-iface))
      (serving-plane-iface := (make-short-circuit-serving-plane-iface))
      (create-plane := epistemic-serving-plane-create)
      (boot! := epistemic-serving-plane-boot!)
      (close! := epistemic-serving-plane-close!)
      (handle! := epistemic-serving-plane-handle!)
      (handle-fast! := epistemic-serving-plane-handle-fast!)
      (metrics := epistemic-serving-plane-metrics)))

(def (EnableEmmuKvShortCircuitServing (inherited :~ object?))
  (.o (:: self inherited)
      (short-circuit-serving := EmmuKvShortCircuitServingExports)))
