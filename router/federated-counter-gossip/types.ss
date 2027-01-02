;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/federated-counter-gossip/types
;;; Module:    Router.federated-counter-gossip
;;;
;;; Sealed Yuanxu Scope Contract and typed records for `Bucket-1` `64B` MAC
;;; Byzantine-resilient cross-node federated hardware-counter 4D Pareto telemetry
;;; gossip coupled with `Kernel.bitplane-dma` `256B` sealed `Super32` scatter-gather
;;; descriptor dispatch (`< 400 LOC`, zero C/FFI, zero OS mutexes).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  RouterFederatedCounterGossipScopeType
  (struct-out router-federated-counter-hub)
  (struct-out router-federated-gossip-ingest-receipt)
  (struct-out router-federated-pareto-and-dma-receipt))

(declare (block) (standard-bindings) (extended-bindings))

(define-type RouterFederatedCounterGossipScopeType
  (.cc (Record
         RouterFederatedCounterGossipProto.:                  [Object]
         router-federated-counter-gossip-metrics:             [ProcedureType]
         reset-router-federated-counter-gossip-metrics!:      [ProcedureType]
         create-router-federated-counter-hub:                 [ProcedureType]
         encode-federated-counter-bucket1-frame:              [ProcedureType]
         router-ingest-federated-counter-gossip!:             [ProcedureType]
         router-aggregate-honest-federated-cost-vector:       [ProcedureType]
         router-step-federated-counter-pareto-and-bitplane-dma!: [ProcedureType]
         router-recertify-federated-counter-gossip-policy!:   [ProcedureType])
       identity: 'router/federated-counter-gossip/scope
       sealed: #t))

(defstruct router-federated-counter-hub
  ((proto              : :t)
   (weave-tenant-id    : :string)
   (weave-domain-u64   : :integer)
   (shared-key-lo      : :fixnum)
   (firewall           : :t)
   (peer-samples-box   : :t)
   (slashed-peers-box  : :t)
   (command-ring       : :t))
  transparent: #t final: #t
  id: tao3k/kontinuum/router/federated-counter-gossip#router-federated-counter-hub)

(defstruct router-federated-gossip-ingest-receipt
  ((admitted?            : :boolean)
   (verdict-tag          : :symbol)
   (peer-id              : :symbol)
   (seq-generation       : :integer)
   (wire-bytes           : :fixnum)
   (mac-verified?        : :boolean)
   (slashed-bond         : :fixnum)
   (effective-risk-mnats : :integer)
   (honest-peer-count    : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/router/federated-counter-gossip#router-federated-gossip-ingest-receipt)

(defstruct router-federated-pareto-and-dma-receipt
  ((admitted?                  : :boolean)
   (action                     : :symbol)
   (honest-peer-count          : :fixnum)
   (worst-wait-us              : :fixnum)
   (worst-dram-bytes           : :fixnum)
   (worst-energy-uj            : :fixnum)
   (worst-risk-mnats           : :fixnum)
   (staged-zero-tear?          : :boolean)
   (committed-quiescent?       : :boolean)
   (circuit-breaker-tripped?   : :boolean)
   (quarantined?               : :boolean)
   (active-champion-proto      : :symbol)
   (superwave-cache-generation : :integer)
   (dma-pack-admitted?         : :boolean)
   (dma-seal-verified?         : :boolean)
   (dma-descriptor-bytes       : :fixnum)
   (dma-scatter-gather-bytes   : :fixnum)
   (dma-dense-bytes            : :fixnum)
   (dma-shannon-gain           : :flonum)
   (dma-compute-wave-path      : :symbol)
   (pending-mask               : :integer)
   (recertified-mask           : :integer))
  transparent: #t final: #t
  id: tao3k/kontinuum/router/federated-counter-gossip#router-federated-pareto-and-dma-receipt)
