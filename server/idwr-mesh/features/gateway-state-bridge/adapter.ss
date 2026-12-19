;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Runtime-to-Gateway Feature Adapter for `Server.IdwrMesh`
;;; (`server/idwr-mesh/features/gateway-state-bridge/adapter.ss`).
;;;
;;; Architectural Responsibility Boundary:
;;;   Keeps `server/idwr-mesh/mesh-gateway-state.ss` and
;;;   `server/idwr-mesh/standard-serving-codec.ss` pure server state / codec
;;;   modules with ZERO direct `:tao3k/kontinuum/runtime/*` imports.
;;;   All thin bridges to `runtime/config/*` and `runtime/dynamical-stability/*`
;;;   are isolated cleanly inside this feature adapter.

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
                 stability-bridge-stats))

(export
  gateway-bridge-default-model-id
  gateway-bridge-dynamic-config-runtime?
  gateway-bridge-dynamic-config-has-domain?
  gateway-bridge-dynamic-config-active-gen
  gateway-bridge-dynamic-config-active-desc
  gateway-bridge-stability-bridge?
  gateway-bridge-create-stability-bridge
  gateway-bridge-stability-sync-config-desc!
  gateway-bridge-stability-stats)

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
