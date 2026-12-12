;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +protocol-registry)`.

(import (only-in :clan/poo/object .o object?)
        "./registry.ss")

(export EmmuKvProtocolRegistryExports
        EnableEmmuKvProtocolRegistry)

(def EmmuKvProtocolRegistryExports
  (.o (feature := 'emmu-kv-protocol-registry)
      (implementation := 'emmu-kv-atomic-protocol-descriptor-registry-and-discovery-projection)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/interface)
      (protocol-registry-iface := (make-protocol-registry-iface))
      (make-protocol-registry := make-protocol-registry)
      (protocol-registry-ids := protocol-registry-ids)
      (protocol-registry-get := protocol-registry-get)
      (protocol-registry-version := protocol-registry-version)
      (protocol-registry-active-responses-proto := protocol-registry-active-responses-proto)
      (protocol-registry-active-router-proto := protocol-registry-active-router-proto)
      (protocol-registry-item-json := protocol-registry-item-json)
      (protocol-registry-discovery-json := protocol-registry-discovery-json)
      (protocol-registry-load-json-datum! := protocol-registry-load-json-datum!)
      (protocol-registry-load-json-file! := protocol-registry-load-json-file!)))

(def (EnableEmmuKvProtocolRegistry (inherited :~ object?))
  (.o (:: self inherited)
      (protocol-registry := EmmuKvProtocolRegistryExports)))
