;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.http-plane`.
;;; Declares the SOLE unified `kontinuum` binary via the Gerbil `exe:` slot
;;; (`serve | gateway | mesh | desktop` subcommands; zero top-level `bin/`).
(.def Build
  defbuild-script:
  (.o spec:
      '("http-json"
        "route-contract"
        "metrics-routes"
        "agent-context-shield"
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
        "emmu-certified-continuation-orchestrator"
        "emmu-unified-serving-plane"
        "kontinuum-serve"
        (exe: "kontinuum" bin: "kontinuum"))))
