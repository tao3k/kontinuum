;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.http-plane`.
;;; Declares the SOLE unified `kontinuum` binary via the Gerbil `exe:` slot
;;; (`serve | gateway | mesh | desktop` subcommands; zero top-level `bin/`),
;;; including its own `-cc-options` / `-ld-options` C-sidecar link flags.
(import (only-in :clan/poo/object .def .o)
        (only-in :std/source this-source-path))

(def %repo-root
  (path-normalize (this-source-path this-source-path "../..")))

;; Resolve native C-sidecar search paths from standard `(gerbil-path)` (zero hardcoded `.gerbil/runtime`, zero build-time disk probe).
(def %exe-cc-opts
  (string-append "-I" (path-expand "csrc/include" %repo-root)
                 (cond-expand (darwin " -fno-asynchronous-unwind-tables -fno-unwind-tables -Wno-disabled-optimization")
                              (else   " -Wno-disabled-optimization"))))

(def %exe-ld-opts
  (let ((gp (gerbil-path)))
    (string-append "-L" (path-expand "runtime" gp)
                   " -L" (path-normalize (path-expand "../runtime" gp))
                   " -lkontinuum_substrate"
                   (cond-expand (darwin " -Wl,-rpath,@loader_path/../runtime -Wl,-no_compact_unwind")
                                (else   " -Wl,-rpath,$ORIGIN/../runtime")))))

(.def Build
  defbuild-script:
  (.o spec:
      `("serve-boot-config"
        "features/short-circuit/bridge"
        "jepa-duplex-serving"
        "jepa-cluster-session-eviction"
        "jepa-cluster-session-registry"
        "weave-mode-dispatch-registry"
        "weave-compound-autotuner-ingress"
        "weave-policy-pipeline-ingress"
        "weave-spec-forest-risk-ingress"
        "weave-wavefront-fabric-ingress"
        "weave-epistemic-fabric-epilogue-ingress"
        "weave-cxl-ub-chained-failover-ingress"
        "weave-bitplane-dma-counter-gossip-ingress"
        "weave-causal-bitplane-pareto-ingress"
        "weave-spacetime-cartridge-ingress"
        "weave-progressive-failover-ingress"
        "weave-subturn-pareto-forest-ingress"
        "jepa-cluster-ingress"
        "epistemic-cascade-telemetry"
        "epistemic-cascade-turns"
        "epistemic-cascade-router"
        "tile-crucible-openapi"
        "tile-crucible-serving"
        "metrics-routes"
        "emmu-resumable-silicon-serving"
        "emmu-streaming-silicon-serving"
        "emmu-durable-checkpoint-serving"
        "emmu-graceful-drain-serving"
        "emmu-observability-quota-serving"
        "emmu-audit-policy-serving"
        "emmu-distributed-protocol-serving"
        "emmu-distributed-handoff-serving"
        "emmu-cluster-quorum-serving"
        "emmu-federated-reconciler-serving"
        "emmu-topology-governor-serving"
        "emmu-federated-bloom-serving"
        "byzantine-gossip-wire-serving"
        "trace-jit-gossip-wire"
        "byzantine-gossip-peer-client"
        "trace-jit-anti-entropy-supervisor"
        "emmu-unified-serving-plane"
        "features/decision-stream/types"
        "features/decision-stream/objects"
        "features/decision-stream/interface"
        "features/escalation-stream/types"
        "features/escalation-stream/objects"
        "features/escalation-stream/interface"
        "features/turn-span-compiler/compiler"
        "decision-collapse-coordinator"
        "features/causal-operator/types"
        "features/causal-operator/objects"
        "features/causal-operator/interface"
        "causal-abduction-bridge"
        "causal-ir-serving-codec"
        "causal-ir-serving-state"
        "causal-ir-serving-executor"
        "causal-ir-serving-bridge"
        "features/decision-head/runtime"
        "features/decision-head/eval"
        "features/decision-head/bridge"
        "features/residency-bootstrap/bootstrap"
        "whitebox-thinking-mcone-search"
        "whitebox-thinking-mcone"
        "whitebox-thinking-ingress"
        "kontinuum-serve"
        "types"
        "objects"
        "interface"
        (exe: "kontinuum" bin: "kontinuum"
              "-cc-options" ,%exe-cc-opts
              "-ld-options" ,%exe-ld-opts))))
