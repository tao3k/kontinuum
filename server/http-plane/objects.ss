;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots http-plane-sync-convergence-requirements)

(def module-name 'http-plane)
(def module-runtime-plane 'actor-plane)
(def library-roots '("features/short-circuit/bridge" "jepa-duplex-serving" "jepa-cluster-session-registry" "weave-mode-dispatch-registry" "weave-compound-autotuner-ingress" "weave-policy-pipeline-ingress" "weave-spec-forest-risk-ingress" "weave-wavefront-fabric-ingress" "weave-epistemic-fabric-epilogue-ingress" "weave-cxl-ub-chained-failover-ingress" "weave-bitplane-dma-counter-gossip-ingress" "weave-causal-bitplane-pareto-ingress" "weave-spacetime-cartridge-ingress" "weave-progressive-failover-ingress" "weave-subturn-pareto-forest-ingress" "jepa-cluster-ingress" "epistemic-cascade-telemetry" "epistemic-cascade-turns" "epistemic-cascade-router" "tile-crucible-serving" "metrics-routes" "byzantine-gossip-wire-serving" "byzantine-gossip-peer-client" "emmu-unified-serving-plane" "features/turn-span-compiler/compiler" "decision-collapse-coordinator" "causal-abduction-bridge" "causal-ir-serving-codec" "causal-ir-serving-state" "causal-ir-serving-executor" "causal-ir-serving-bridge" "features/decision-head/runtime" "features/decision-head/eval" "features/decision-head/bridge" "whitebox-thinking-mcone" "whitebox-thinking-ingress" "kontinuum-serve"))
(def http-plane-sync-convergence-requirements
  '(REQ-HPSC-1 REQ-HPSC-2 REQ-HPSC-3 REQ-HPSC-4 REQ-HPSC-5 REQ-HPSC-6))
