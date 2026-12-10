;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.emmu-kv-tiering-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("kv-scope"
        "kv-tiering"
        "kv-disk-store"
        "kv-offload"
        "kv-slice-worker"
        "graph-kv-serve"
        "memory-governor-policy"
        "memory-governor"
        "checkpoint-protocol"
        "moe-strata-cache"
        "prompt-prefix-cache"
        "lineage-pool"
        "emmu-kv-server-plane")))
