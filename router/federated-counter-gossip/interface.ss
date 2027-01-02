;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Canonical Yuanxu module interface for `Router.federated-counter-gossip`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export FederatedCounterGossip)

(.def FederatedCounterGossip
  identity: 'federated-counter-gossip
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.bucket1-mac-federated-counter-pareto-gossip
          kontinuum.cap.downward-kernel-bitplane-scatter-gather-dma
          kontinuum.cap.byzantine-resilient-quiescent-superwave)
  core:
  (.o admissions: (.o)
      scope-contract: RouterFederatedCounterGossipScopeType
      exports:
      (export-impl-slots impl.
        RouterFederatedCounterGossipProto.
        router-federated-counter-gossip-metrics
        reset-router-federated-counter-gossip-metrics!
        create-router-federated-counter-hub
        encode-federated-counter-bucket1-frame
        router-ingest-federated-counter-gossip!
        router-aggregate-honest-federated-cost-vector
        router-step-federated-counter-pareto-and-bitplane-dma!
        router-recertify-federated-counter-gossip-policy!))
  features: (.o))
