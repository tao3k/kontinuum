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

;; Resolve native C-sidecar directory from standard `(gerbil-path)` (zero hardcoded `.gerbil/runtime`).
(def %runtime-dir
  (let* ((gp (gerbil-path))
         (d  (path-expand "runtime" gp)))
    (if (file-exists? d) d (path-normalize (path-expand "../runtime" gp)))))

(def %exe-cc-opts
  (string-append "-I" (path-expand "csrc/include" %repo-root) " -D___SINGLE_HOST_LIMIT=512"
                 (cond-expand (darwin " -fno-asynchronous-unwind-tables -fno-unwind-tables -Wno-disabled-optimization") (else ""))))

(def %exe-ld-opts
  (string-append "-L" %runtime-dir " -lkontinuum_substrate"
                 (cond-expand (darwin " -Wl,-rpath,@loader_path/../runtime -Wl,-no_compact_unwind")
                              (else   " -Wl,-rpath,$ORIGIN/../runtime"))))

(.def Build
  defbuild-script:
  (.o spec:
      `("http-json"
        "route-contract"
        "features/route-dispatch/types"
        "features/route-dispatch/objects"
        "features/route-dispatch/interface"
        "serve-boot-config"
        "epistemic-wire-codec"
        "epistemic-short-circuit-adapter"
        "http-five-tier-router"
        "tile-crucible-openapi"
        "tile-crucible-serving"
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
        "emmu-unified-serving-plane"
        "features/decision-stream/types"
        "features/decision-stream/objects"
        "features/decision-stream/interface"
        "features/escalation-stream/types"
        "features/escalation-stream/objects"
        "features/escalation-stream/interface"
        "turn-span-compiler"
        "decision-collapse-coordinator"
        "features/causal-operator/types"
        "features/causal-operator/objects"
        "features/causal-operator/interface"
        "causal-abduction-bridge"
        "causal-ir-serving-codec"
        "causal-ir-serving-state"
        "causal-ir-serving-executor"
        "causal-ir-serving-bridge"
        "decision-head-runtime"
        "decision-head-eval"
        "decision-head-adapter"
        "single-machine-residency-bootstrap"
        "kontinuum-serve"
        (exe: "kontinuum" bin: "kontinuum"
              "-cc-options" ,%exe-cc-opts
              "-ld-options" ,%exe-ld-opts))))
