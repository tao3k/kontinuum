;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for the True-SMP Kontinuum Server module.
;;; Yuanxu automatically traverses the exact Gerbil `(import ...)` closure from
;;; these 5 root modules inside `server/` when projecting `(.get Server __std-make-spec)`.
(.def Build
  defbuild-script:
  (.o spec:
      '("scheduler-plane/scheduler-core"
        "actor-protocol/serve-ensemble"
        "actor-protocol/cluster-router"
        "actor-protocol/shm-slab-lane"
        "actor-protocol/offheap-data-lane"
        "actor-protocol/offheap-session"
        "actor-protocol/merkle-kv-prefix"
        "actor-protocol/branch-steal-mesh"
        "actor-protocol/single-flight-forest"
        "actor-protocol/spec-memo-tree"
        "actor-protocol/silicon-concurrency"
        "actor-protocol/cluster-request-cascade"
        "actor-protocol/triple-overlap-scheduler"
        "actor-protocol/idwr-inline-router"
        "actor-protocol/epistemic-mmu"
        "actor-protocol/epistemic-mmu-cst"
        "actor-protocol/epistemic-mmu-policy"
        "actor-protocol/epistemic-mmu-frame"
        "actor-protocol/epistemic-mmu-coordinator"
        "actor-protocol/epistemic-mmu-agent-protocol"
        "actor-protocol/epistemic-mmu-expert-vm"
        "actor-protocol/expert-mesh-directory"
        "actor-protocol/expert-raw-slab-lane"
        "actor-protocol/residency-mesh-bridge"
        "scheduler-plane/cadence-evolution-bootstrap"
        "scheduler-plane/causal-dispatch"
        "smp-plane/smp-quant"
        "kv-tiering-plane/lazy-expert-loader")))
