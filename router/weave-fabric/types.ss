;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/weave-fabric/types
;;; Module:    Router.weave-fabric (Top-Level WEAVE Cluster & Zero-Trust Affinity Router)
;;;
;;; Typed WEAVE Worker Descriptors, Routing Envelopes, Decision Receipts, and
;;; Sealed Scope Contract surpassing `vllm-router` 1D prefix routing (< 400 LOC).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        :tao3k/kontinuum/router/endogenous-substrate/types)

(export
  (struct-out weave-worker-node)
  (struct-out weave-routing-request)
  (struct-out weave-route-decision)
  WeaveFabricRouterScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct weave-worker-node
  ((worker-id                : :symbol)
   (weave-tenant-id          : :string)
   (weave-domain-u64         : :integer)
   (arch-sort                : :symbol)
   (model-epoch              : :fixnum)
   (cached-split-merkle-blks : :list)
   (prefix-ordered-blks      : :list)
   (resident-experts-by-lyr  : :vector)
   (resident-spectral-sig256 : :u64vector)
   (inflight-queue-depth     : :fixnum)
   (max-slo-queue-depth      : :fixnum)
   (supports-e-univ?         : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/router#weave-worker-node)

(defstruct weave-routing-request
  ((request-id               : :string)
   (weave-tenant-id          : :string)
   (weave-domain-u64         : :integer)
   (source-arch-sort         : :symbol)
   (model-epoch              : :fixnum)
   (split-merkle-blks        : :list)
   (intent-spectral-sig256   : :u64vector)
   (inferred-experts-by-lyr  : :vector)
   (allow-e-univ-fallback?   : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/router#weave-routing-request)

(defstruct weave-route-decision
  ((admitted?                    : :boolean)
   (selected-worker-id           : :symbol)
   (transport-sort               : :symbol)
   (tenant-isolated?             : :boolean)
   (cross-tenant-rejected        : :fixnum)
   (cross-arch-e-iso-rejected    : :fixnum)
   (reused-split-merkle-blocks   : :fixnum)
   (delta-split-merkle-blocks    : :fixnum)
   (vllm-1d-prefix-reused-blocks : :fixnum)
   (expert-affinity-hits         : :fixnum)
   (cold-expert-reloads          : :fixnum)
   (weave-shannon-cost-bytes     : :integer)
   (vllm-prefix-baseline-bytes   : :integer)
   (weave-vs-vllm-shannon-gain   : :flonum)
   (envelope-attest-fnv64        : :integer))
  transparent: #t final: #t id: tao3k/kontinuum/router#weave-route-decision)

(define-type WeaveFabricRouterScopeType
  (.cc (Record WeaveFabricRouterProto.:           [RouterProtoType]
               weave-fabric-router-metrics:       [RouterProcedureType]
               reset-weave-fabric-router-metrics!: [RouterProcedureType]
               weave-1d-prefix-lcp-blocks:        [RouterProcedureType]
               weave-split-merkle-reused-blocks:  [RouterProcedureType]
               weave-route-cluster-request!:      [RouterProcedureType]
               weave-recertify-fabric-policy!:    [RouterProcedureType]
               WeaveJepaEpistemicAffinityProto.:  [RouterProtoType]
               weave-jepa-epistemic-metrics:      [RouterProcedureType]
               reset-weave-jepa-epistemic-metrics!: [RouterProcedureType]
               weave-route-jepa-epistemic-request!: [RouterProcedureType]
               weave-recertify-jepa-epistemic-affinity-policy!: [RouterProcedureType])
       identity: 'router/weave-fabric/scope
       sealed: #t))
