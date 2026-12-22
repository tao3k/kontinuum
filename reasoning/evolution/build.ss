;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Reasoning.evolution`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("ascent-evolution-federation-oracle"
        "engine"
        "ensemble-federation"
        "gossip-scoring"
        "overclock-pareto"
        "reasoning-sync-governor"
        "regime-markov-predictor"
        "self-evolution-loop"
        "epistemic-memory-evolution"
        "epistemic-dsl-sexpr-codec"
        "epistemic-dsl-self-evolution"
        "federated-strategy-gossip"
        "regime-champion-memory"
        "transport-interface"
        "wave-window-meter"
        "workload-feedback-mutator"
        "features/event-driven-wire-guard/types"
        "features/reasoning-sync-governor/types"
        "features/causal-anti-collapse/types"
        "features/optimizer/types"
        "features/optimizer/pareto-frontier"
        "features/optimizer/causal-context"
        "features/optimizer/causal-frontier"
        "features/optimizer/halt-target-envelope"
        "features/optimizer/silicon-law-transfer"
        "features/optimizer/constraint-revision"
        (gxc: "features/causal-anti-collapse/policy-spec"
              (extra-inputs: ("reasoning/evolution/features/causal-anti-collapse/specs/causal-anti-collapse-default.json")))
        "types"
        "features/event-driven-wire-guard/objects"
        "features/event-driven-wire-guard/interface"
        "ensemble-wire"
        "disagg-cluster"
        "capacity-rebalance"
        "failover-migration"
        "lineage-replay-guard"
        "epoch-quorum-consensus"
        "prefix-directory"
        "speculative-mesh"
        "federation-meta-governance"
        "features/reasoning-sync-governor/objects"
        "features/causal-anti-collapse/signals"
        "features/causal-anti-collapse/objects"
        "features/optimizer/objects"
        "features/optimizer/graph-loop-confirmation"
        "features/optimizer/graph-loop-projection"
        "features/optimizer/wave-runner"
        "features/optimizer/superwave-mixin"
        "optimizer"
        "objects"
        "features/reasoning-sync-governor/interface"
        "features/causal-anti-collapse/interface"
        "features/optimizer/interface"
        "interface")))
