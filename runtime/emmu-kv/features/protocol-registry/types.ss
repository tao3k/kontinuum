;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +protocol-registry)`
;;; (`runtime/emmu-kv/features/protocol-registry/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ProtocolRegistryIface)
  EmmuKvProtocolRegistryFeatureContract)

(interface ProtocolRegistryIface
  (create-registry)
  (ids reg)
  (get-entry reg id)
  (version reg)
  (active-responses-proto reg)
  (active-router-proto reg)
  (item-json reg id)
  (discovery-json reg)
  (load-json-datum! reg datum))

(def EmmuKvProtocolRegistryFeatureContract
  (make-feature-scope-contract
    'emmu-kv/protocol-registry-feature
    'protocol-registry
    'emmu-kv-protocol-registry
    'emmu-kv-atomic-protocol-descriptor-registry-and-discovery-projection
    required-export-slot: 'protocol-registry-iface))
