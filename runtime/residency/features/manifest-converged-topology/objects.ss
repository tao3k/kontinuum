;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +manifest-converged-topology)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/residency/topology-governor)

(export EmmuManifestConvergedTopologyExports
        EnableEmmuManifestConvergedTopology)

(def EmmuManifestConvergedTopologyExports
  (.o (feature := 'manifest-converged-topology)
      (library := 'tao3k/kontinuum/runtime/residency/features/manifest-converged-topology/interface)
      (topology-governor-caps := topology-governor-caps)
      (emmu-has-topology-governor? := emmu-has-topology-governor?)
      (emmu-distributed-control-routes-manifest := emmu-distributed-control-routes-manifest)
      (emmu-distributed-control-primary-route? := emmu-distributed-control-primary-route?)
      (make-topology-governor-coordinator := make-topology-governor-coordinator)
      (topology-governor-compute-seal := topology-governor-compute-seal)
      (topology-governor-verify-seal := topology-governor-verify-seal)
      (topology-governor-score-peer! := topology-governor-score-peer!)
      (topology-governor-rank-peers! := topology-governor-rank-peers!)
      (topology-governor-plan-sla-evacuation! := topology-governor-plan-sla-evacuation!)
      (topology-governor-evaluate-rebalance! := topology-governor-evaluate-rebalance!)
      (topology-governor-last-epoch := topology-governor-last-epoch)
      (topology-governor-telemetry := topology-governor-telemetry)))

(def (EnableEmmuManifestConvergedTopology (inherited :~ object?))
  (.o (:: self inherited)
      (manifest-converged-topology := EmmuManifestConvergedTopologyExports)))
