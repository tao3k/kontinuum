;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +kv-scope)`.

(import (only-in :clan/poo/object .o object?)
        "./scope.ss")

(export EmmuKvKvScopeExports
        EnableEmmuKvKvScope)

(def EmmuKvKvScopeExports
  (.o (feature := 'emmu-kv-kv-scope)
      (implementation := 'emmu-kv-four-tuple-prefix-isolation-scope)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/interface)
      (kv-scope-iface := (make-kv-scope-iface))
      (default-kv-scope := default-kv-scope)
      (kv-scope-with-producer := kv-scope-with-producer)
      (parse-kv-scope := parse-kv-scope)
      (kv-scope-admit-prefix := kv-scope-admit-prefix)
      (kv-scope->hash := kv-scope->hash)
      (kv-scope-metrics := kv-scope-metrics)
      (reset-kv-scope-metrics! := reset-kv-scope-metrics!)))

(def (EnableEmmuKvKvScope (inherited :~ object?))
  (.o (:: self inherited)
      (kv-scope := EmmuKvKvScopeExports)))
