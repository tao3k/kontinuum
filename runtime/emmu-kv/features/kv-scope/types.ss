;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +kv-scope)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out KvScopeIface)
  EmmuKvKvScopeFeatureContract)

(interface KvScopeIface
  (default-scope producer-key)
  (with-producer scope producer-key)
  (parse-scope req-obj live-producer-key)
  (admit-prefix cached req cached-prefix req-prefix)
  (scope->hash scope decision-reason)
  (metrics)
  (reset-metrics!))

(def EmmuKvKvScopeFeatureContract
  (make-feature-scope-contract
    'emmu-kv/kv-scope-feature
    'kv-scope
    'emmu-kv-kv-scope
    'emmu-kv-four-tuple-prefix-isolation-scope
    required-export-slot: 'kv-scope-iface))
