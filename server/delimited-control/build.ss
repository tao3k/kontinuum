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
        "ascent-workflow-planner"
        "proof-ledger"
        "dag-auto-merge"
        "workflow-engine"
        "incremental-reverify"
        "gateway-dynamic-config"
        "http-agent-routes"
        "http-session-routes"
        "http-proof-routes"
        "http-sse"
        "cli")))
