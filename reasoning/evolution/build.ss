;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Reasoning.evolution`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("ascent-evolution-federation-oracle"
        "atomic"
        "engine"
        "ensemble-federation"
        "gossip-scoring"
        "overclock-pareto"
        "reasoning-sync-governor"
        "regime-markov-predictor"
        "self-evolution-loop"
        "federated-strategy-gossip"
        "regime-champion-memory"
        "transport-interface"
        "ensemble-wire"
        "disagg-cluster"
        "capacity-rebalance"
        "failover-migration"
        "lineage-replay-guard"
        "epoch-quorum-consensus"
        "prefix-directory"
        "speculative-mesh"
        "federation-meta-governance"
        "wave-window-meter"
        "workload-feedback-mutator")))
