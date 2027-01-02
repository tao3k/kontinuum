;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +protocol-registry)`.

(import (only-in :clan/poo/object .o object?)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
                 c-kont-idwr-unified-8d-gateway-admitted
                 c-kont-idwr-standard-serving-protocol-admitted
                 c-kont-idwr-state-handoff-unified-proto-admitted
                 c-kont-idwr-cluster-traffic-governance-admitted)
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
      (protocol-registry-load-json-file! := protocol-registry-load-json-file!)
      (unified-8d-gateway-admitted? := (lambda (v) (= (c-kont-idwr-unified-8d-gateway-admitted v) 1)))
      (standard-serving-protocol-admitted? := (lambda (v) (= (c-kont-idwr-standard-serving-protocol-admitted v) 1)))
      (state-handoff-proto-admitted? := (lambda (v) (= (c-kont-idwr-state-handoff-unified-proto-admitted v) 1)))
      (cluster-traffic-governance-admitted? := (lambda (v) (= (c-kont-idwr-cluster-traffic-governance-admitted v) 1)))))

(def (EnableEmmuKvProtocolRegistry (inherited :~ object?))
  (.o (:: self inherited)
      (protocol-registry := EmmuKvProtocolRegistryExports)))
