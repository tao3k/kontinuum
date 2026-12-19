;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.delimited-control`.
;;; `cli` is compiled as a library module and dispatched by the single unified
;;; `kontinuum` binary declared in `server/http-plane/build.ss` (`desktop` / `gateway`).
(.def Build
  defbuild-script:
  (.o spec:
      '("control-plane"
        "resilient-search"
        "checkpoint"
        "streaming"
        "session-timeline-dag"
        "session-timeline-persistence"
        "session-timeline-store"
        "session-timeline"
        "proof-ledger"
        "dag-auto-merge"
        "workflow-engine"
        "incremental-reverify"
        "gateway-dynamic-config"
        "stratum-graph-wire"
        "epistemic-collapse-gateway"
        "http-agent-routes"
        "http-session-routes"
        "http-proof-routes"
        "features/http-sse/adapter"
        "http-sse"
        "serve"
        "cli"
        "features/continuation-checkpoint/types"
        "features/crash-recovery/types"
        "features/entropy-prune/types"
        "features/epistemic-fork/types"
        "features/http-sse/types"
        "features/preemption/types"
        "features/streaming-emit/types"
        "features/tool-park/types"
        "types"
        "features/continuation-checkpoint/objects"
        "features/crash-recovery/objects"
        "features/entropy-prune/objects"
        "features/epistemic-fork/objects"
        "features/http-sse/objects"
        "features/preemption/objects"
        "features/streaming-emit/objects"
        "features/tool-park/objects"
        "objects"
        "features/continuation-checkpoint/interface"
        "features/crash-recovery/interface"
        "features/entropy-prune/interface"
        "features/epistemic-fork/interface"
        "features/http-sse/interface"
        "features/preemption/interface"
        "features/streaming-emit/interface"
        "features/tool-park/interface"
        "interface")))
