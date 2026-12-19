;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Runtime-to-Gateway Feature Adapter for `Server.IdwrMesh`
;;; (`server/idwr-mesh/features/gateway-state-bridge/adapter.ss`).
;;;
;;; Architectural Responsibility Boundary:
;;;   Keeps `server/idwr-mesh/mesh-gateway-state.ss`, `mesh-gateway-codec.ss`,
;;;   `standard-serving-codec.ss`, `standard-serving-routes.ss`,
;;;   `state-handoff-routes.ss`, and `cluster-traffic-governance-routes.ss`
;;;   pure server transport / route / state / codec modules with ZERO direct
;;;   `:tao3k/kontinuum/runtime/*` imports.
;;;   All thin bridges to `runtime/config/*`, `runtime/dynamical-stability/*`,
;;;   and `runtime/emmu-kv/*` are isolated cleanly inside this feature adapter.

(import (only-in :tao3k/kontinuum/runtime/config/cli-bridge
                 active-serve-default-model-id)
        (only-in :tao3k/kontinuum/runtime/config/dynamic-config
                 dynamic-config-runtime?
                 dynamic-config-domain-ids
                 dynamic-config-active-gen
                 dynamic-config-active-desc)
        (only-in :tao3k/kontinuum/runtime/dynamical-stability/features/wavefront-bridge/objects
                 stability-wavefront-bridge?
                 create-stability-wavefront-bridge
                 stability-bridge-sync-config-desc!
                 stability-bridge-stats)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
                 c-kont-idwr-unified-8d-gateway-admitted)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
                 emmu-cache-pack-stats-alist)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
                 protocol-registry-version
                 protocol-registry-ids
                 protocol-registry-discovery-json)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/traffic
                 ascent-verify-traffic-admission
                 ascent-verify-traffic-canary-plan
                 traffic-safe-target-string?))

(export
  gateway-bridge-default-model-id
  gateway-bridge-dynamic-config-runtime?
  gateway-bridge-dynamic-config-has-domain?
  gateway-bridge-dynamic-config-active-gen
  gateway-bridge-dynamic-config-active-desc
  gateway-bridge-stability-bridge?
  gateway-bridge-create-stability-bridge
  gateway-bridge-stability-sync-config-desc!
  gateway-bridge-stability-stats
  gateway-bridge-unified-8d-contract-admitted?
  gateway-bridge-emmu-pack-stats-alist
  gateway-bridge-protocol-registry-version
  gateway-bridge-protocol-registry-ids
  gateway-bridge-protocol-registry-discovery-json
  gateway-bridge-verify-traffic-admission
  gateway-bridge-verify-traffic-canary-plan
  gateway-bridge-traffic-safe-target-string?)

(declare (block) (standard-bindings) (extended-bindings))

(def (gateway-bridge-default-model-id (fallback : :string := "")) => :string
  (let ((mid (active-serve-default-model-id fallback)))
    (if (string? mid) mid fallback)))

(def (gateway-bridge-dynamic-config-runtime? obj) => :boolean
  (and (dynamic-config-runtime? obj) #t))

(def (gateway-bridge-dynamic-config-has-domain? rt (domain : :symbol)) => :boolean
  (and (dynamic-config-runtime? rt)
       (memq domain (dynamic-config-domain-ids rt))
       #t))

(def (gateway-bridge-dynamic-config-active-gen rt (domain : :symbol)) => :fixnum
  (:- (dynamic-config-active-gen rt domain) :fixnum))

(def (gateway-bridge-dynamic-config-active-desc rt (domain : :symbol))
  (dynamic-config-active-desc rt domain))

(def (gateway-bridge-stability-bridge? obj) => :boolean
  (and (stability-wavefront-bridge? obj) #t))

(def (gateway-bridge-create-stability-bridge)
  (create-stability-wavefront-bridge))

(def (gateway-bridge-stability-sync-config-desc! br desc) => :boolean
  (and (stability-bridge-sync-config-desc! br desc) #t))

(def (gateway-bridge-stability-stats br)
  (stability-bridge-stats br))

(def (gateway-bridge-unified-8d-contract-admitted? (v : :u32vector)) => :boolean
  (= (c-kont-idwr-unified-8d-gateway-admitted v) 1))

(def (gateway-bridge-emmu-pack-stats-alist ec)
  (if ec (emmu-cache-pack-stats-alist ec) '()))

(def (gateway-bridge-protocol-registry-version reg)
  (protocol-registry-version reg))

(def (gateway-bridge-protocol-registry-ids reg)
  (protocol-registry-ids reg))

(def (gateway-bridge-protocol-registry-discovery-json reg)
  (protocol-registry-discovery-json reg))

(def (gateway-bridge-verify-traffic-admission
       prio has-tok? c-infl max-shed max-rpm burst c-weight forbid-c)
  (ascent-verify-traffic-admission
    prio has-tok? c-infl max-shed max-rpm burst c-weight forbid-c))

(def (gateway-bridge-verify-traffic-canary-plan
       b-idxs m-idxs drg-idxs drd-idxs slp-idxs q-idxs unh-idxs
       weight tgt-nonempty? sticky-pin?)
  (ascent-verify-traffic-canary-plan
    b-idxs m-idxs drg-idxs drd-idxs slp-idxs q-idxs unh-idxs
    weight tgt-nonempty? sticky-pin?))

(def (gateway-bridge-traffic-safe-target-string? s) => :boolean
  (and (traffic-safe-target-string? s) #t))
