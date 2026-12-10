;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.actor-protocol`.
(.def Build
  defbuild-script:
  (.o spec:
      '("serve-ensemble"
        "actor-dispatch-pool"
        "ensemble-peer-rx"
        "cluster-router"
        "shm-slab-lane"
        "offheap-data-lane"
        "offheap-session"
        "pd-delta-stream"
        "merkle-kv-prefix"
        "branch-steal-mesh"
        "single-flight-forest"
        "spec-memo-tree"
        "silicon-concurrency"
        "cluster-request-cascade"
        "triple-overlap-scheduler"
        "idwr-inline-router"
        "idwr-engine-mesh"
        "idwr-ascent-mesh"
        "idwr-actor-amb"
        "idwr-mesh-actor"
        "idwr-formal-oracles"
        "idwr-triplane-tx"
        "idwr-nested-triplane"
        "expert-mesh-directory"
        "expert-raw-slab-lane"
        "adaptive-actor-types"
        "adaptive-actor-supervisor"
        "serving-supervisor-runtime"
        "residency-mesh-bridge"
        "span-serving-turn-exec"
        "span-serving-actor"
        "mcone-hole-turn-exec"
        "mcone-hole-actor"
        "bitplane-fastweight-turn-exec"
        "bitplane-fastweight-actor"
        "serving-convergence-turn"
        "serving-convergence-actor")))
