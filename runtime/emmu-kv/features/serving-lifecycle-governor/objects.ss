;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +serving-lifecycle-governor)`.
;;; Publishes the single-authority EMMU serving lifecycle coordinator governing
;;; zero-raw-mutex HTTP serving convergence on native Gerbil Actor and `:std/sync`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor)

(export EmmuServingLifecycleExports
        EnableEmmuServingLifecycleGovernor)

(def EmmuServingLifecycleExports
  (.o (feature := 'serving-lifecycle-governor)
      (implementation := 'native-actor-sync-governed-http-plane)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/serving-lifecycle-governor/interface)
      (coordinator := ServingLifecycleGovernorCoordinator.)
      (contract := EmmuServingLifecycleContract)
      (create-service-cell := create-serving-singleton-cell)
      (peek-service-cell := serving-cell-peek)
      (service-cell-epoch := serving-cell-epoch)
      (get-or-init-service-cell! := serving-cell-get-or-init!)
      (swap-service-cell! := serving-cell-swap!)
      (reset-service-cell-with! := serving-cell-reset-with!)
      (clear-service-cell! := serving-cell-clear!)
      (valid-dir-path? := serving-valid-dir-path?)
      (safe-unlink-regular! := serving-safe-unlink-regular!)
      (guarded-observer-dispatch! := serving-guarded-observer-dispatch!)
      (bounded-signed-decimal := serving-bounded-signed-decimal)
      (summary := serving-lifecycle-governor-summary)))

(def (EnableEmmuServingLifecycleGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (serving-lifecycle-governor := EmmuServingLifecycleExports)))
