;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.actor-protocol`.
(.def Build
  defbuild-script:
  (.o spec:
      '("serve-ensemble"
        "native-actor-dispatch-pool"
        "cluster-router"
        "shm-slab-lane"
        "offheap-data-lane"
        "offheap-session"
        "merkle-kv-prefix"
        "branch-steal-mesh"
        "single-flight-forest"
        "spec-memo-tree"
        "silicon-concurrency"
        "cluster-request-cascade"
        "triple-overlap-scheduler"
        "idwr-scheme-emmu-scope"
        "idwr-inline-router"
        "idwr-engine-mesh"
        "idwr-ascent-mesh"
        "idwr-actor-amb"
        "idwr-mesh-actor"
        "idwr-formal-oracles"
        "idwr-triplane-tx"
        "idwr-nested-triplane"
        "epistemic-mmu"
        "epistemic-mmu-cst"
        "epistemic-mmu-policy"
        "epistemic-mmu-frame"
        "epistemic-mmu-coordinator"
        "epistemic-mmu-agent-protocol"
        "epistemic-mmu-expert-vm"
        "expert-mesh-directory"
        "expert-raw-slab-lane"
        "residency-mesh-bridge"
        "adaptive-actor-plan"
        "adaptive-actor-types"
        "adaptive-actor-supervisor"
        "span-serving-actor"
        "mcone-hole-actor"
        "bitplane-fastweight-actor"
        "live-serving-convergence-actor")))
