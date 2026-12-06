;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.delimited-control`.
;;; Declares the unified desktop CLI directly via the Gerbil `exe:` slot
;;; (no separate `bin/` clutter).
(.def Build
  defbuild-script:
  (.o spec:
      '("control-plane"
        "resilient-search"
        "checkpoint"
        "streaming"
        "session-timeline"
        "proof-ledger"
        "dag-auto-merge"
        "workflow-engine"
        "incremental-reverify"
        "http-agent-routes"
        "http-session-routes"
        "http-proof-routes"
        "http-sse"
        (exe: "cli" bin: "kontinuum"))))
