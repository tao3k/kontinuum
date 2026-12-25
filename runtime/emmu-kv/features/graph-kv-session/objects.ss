;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +graph-kv-session)`.

(import (only-in :clan/poo/object .o object?)
        "./session.ss")

(export EmmuKvGraphKvSessionExports
        EnableEmmuKvGraphKvSession)

(def EmmuKvGraphKvSessionExports
  (.o (feature := 'emmu-kv-graph-kv-session)
      (implementation := 'emmu-kv-linearized-graph-kv-session-store)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/interface)
      (graph-kv-session-iface := (make-graph-kv-session-iface))
      (gkv-json-value? := gkv-json-value?)
      (create-graph-kv-store := create-graph-kv-store)
      (graph-kv-compile-request! := graph-kv-compile-request!)
      (graph-kv-store-stats := graph-kv-store-stats)
      (graph-kv-store-clear! := graph-kv-store-clear!)))

(def (EnableEmmuKvGraphKvSession (inherited :~ object?))
  (.o (:: self inherited)
      (graph-kv-session := EmmuKvGraphKvSessionExports)))
