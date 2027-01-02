;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +graph-kv-session)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out GraphKvSessionIface)
  EmmuKvGraphKvSessionFeatureContract)

(interface GraphKvSessionIface
  (json-value? x)
  (create-store)
  (compile-request! store obj live-epoch-id live-producer-key)
  (store-stats store)
  (store-clear! store))

(def EmmuKvGraphKvSessionFeatureContract
  (make-feature-scope-contract
    'emmu-kv/graph-kv-session-feature
    'graph-kv-session
    'emmu-kv-graph-kv-session
    'emmu-kv-linearized-graph-kv-session-store
    required-export-slot: 'graph-kv-session-iface))
