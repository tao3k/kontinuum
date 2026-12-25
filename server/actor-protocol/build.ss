;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.actor-protocol`.
(.def Build
  defbuild-script:
  (.o spec:
      '("idwr-mesh-actor"
        "idwr-formal-oracles"
        "idwr-triplane-tx"
        "idwr-nested-triplane"
        "serving-convergence-turn"
        "serving-convergence-actor"
        "idwr-markov-moe-mesh"
        "portable-checkpoint-actor"
        "tree-repair-actor"
        "engine-direct-lanes"
        "engine-actor"
        "features/staging-transport/types"
        "features/staging-transport/objects"
        "features/staging-transport/shannon-roofline-policy"
        "features/staging-transport/nm-async-scheduler"
        "features/staging-transport/ensemble-wire-adapter"
        "features/staging-transport/pd-staging-handoff"
        "features/staging-transport/batch-direct-tx"
        "features/staging-transport/batch-stream"
        "features/staging-transport/batch-rx-stream"
        "features/staging-transport/pd-tree-race"
        "features/staging-transport/tri-backend-controller"
        "features/staging-transport/control-plane-handshake"
        "features/staging-transport/federation-session"
        "features/staging-transport/hardware-capability-probe"
        "features/staging-transport/ensemble-control-actor"
        "features/staging-transport/federation-gossip-cadence"
        "features/staging-transport/interface"
        "serve-ensemble"
        "cluster-placement"
        "cluster-race-quorum-dispatch"
        "pd-handoff"
        "features/staging-transport/cluster-staging-bridge"
        "features/staging-transport/cluster-staging-rx-bridge"
        "cluster-router"
        "types"
        "objects"
        "interface")))
