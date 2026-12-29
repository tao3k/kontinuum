;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Yuanxu Feature Assembly for `Server.IdwrMesh` Gateway
;;; (`server/http-plane/features/cluster-gateway/gateway-feature-assembly.ss`).
;;;
;;; Single-glance NixOS-style `def-feature-assembly` composing ONLY canonical
;;; Yuanxu `Feature` interfaces directly — ZERO redundant passthrough adapter
;;; layers, ZERO duplicated forwarding wrappers, ZERO flat runtime imports inside
;;; pure HTTP server cores.

(import (only-in :clan/poo/object .o .@)
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 def-feature-assembly
                 feature-assembly-enabled-list
                 feature-assembly-enabled?)
        (rename-in :tao3k/kontinuum/runtime/config/features/governed-reload/interface
                   (Feature ConfigGovernedReloadFeature))
        (rename-in :tao3k/kontinuum/runtime/config/features/policy-envelope/interface
                   (Feature ConfigPolicyEnvelopeFeature))
        (rename-in :tao3k/kontinuum/runtime/emmu-kv/features/mesh-serving-sync-governor/interface
                   (Feature MeshServingSyncFeature))
        (rename-in :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/interface
                   (Feature MeshEmmuCacheFeature))
        (rename-in :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/interface
                   (Feature ProtocolRegistryFeature))
        (rename-in :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/interface
                   (Feature AscentGovernanceFeature))
        (rename-in :tao3k/kontinuum/reasoning/causal-stability/features/wavefront-stability/interface
                   (Feature DynamicalStabilityFeature)))

(export
  IdwrMeshGatewayFeatures.
  idwr-mesh-gateway-enabled-features
  idwr-mesh-gateway-feature-enabled?)

(def-feature-assembly IdwrMeshGatewayFeatures.
  base: (.o (role := 'idwr-mesh-gateway))
  enable:
    ((governed-reload            ConfigGovernedReloadFeature #t)
     (policy-envelope            ConfigPolicyEnvelopeFeature #t)
     (mesh-serving-sync-governor MeshServingSyncFeature      #t)
     (mesh-emmu-cache            MeshEmmuCacheFeature        #t)
     (protocol-registry          ProtocolRegistryFeature     #t)
     (ascent-governance          AscentGovernanceFeature     #t)
     (dynamical-stability        DynamicalStabilityFeature   #t)))

(def (idwr-mesh-gateway-enabled-features) => :list
  (feature-assembly-enabled-list IdwrMeshGatewayFeatures.))

(def (idwr-mesh-gateway-feature-enabled? (slot-name : :symbol)) => :boolean
  (feature-assembly-enabled? IdwrMeshGatewayFeatures. slot-name))
