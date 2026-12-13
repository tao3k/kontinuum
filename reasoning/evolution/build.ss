;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Reasoning.evolution`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("atomic"
        "transport-interface"
        "engine"
        "reasoning-sync-governor"
        "ascent-evolution-federation-oracle"
        "capacity-rebalance"
        "disagg-cluster"
        "ensemble-federation"
        "ensemble-wire"
        "epoch-quorum-consensus"
        "failover-migration"
        "federated-strategy-gossip"
        "federation-meta-governance"
        "gossip-scoring"
        "lineage-replay-guard"
        "overclock-pareto"
        "prefix-directory"
        "regime-champion-memory"
        "regime-markov-predictor"
        "self-evolution-loop"
        "speculative-mesh"
        "wave-window-meter"
        "workload-feedback-mutator")))
