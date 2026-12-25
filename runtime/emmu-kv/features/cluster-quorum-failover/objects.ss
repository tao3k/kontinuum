;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +cluster-quorum-failover)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover)

(export EmmuClusterQuorumFailoverExports
        EnableEmmuClusterQuorumFailover)

(def EmmuClusterQuorumFailoverExports
  (.o (feature := 'cluster-quorum-failover)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/cluster-quorum-failover/interface)
      (cluster-quorum-failover-caps := cluster-quorum-failover-caps)
      (emmu-has-cluster-quorum-failover? := emmu-has-cluster-quorum-failover?)
      (make-cluster-quorum-failover-coordinator := make-cluster-quorum-failover-coordinator)
      (cluster-quorum-hash-id := cluster-quorum-hash-id)
      (cluster-quorum-acquire-lease! := cluster-quorum-acquire-lease!)
      (cluster-quorum-step-circuit! := cluster-quorum-step-circuit!)
      (cluster-quorum-peer-allowed? := cluster-quorum-peer-allowed?)
      (cluster-quorum-compute-tx-seal := cluster-quorum-compute-tx-seal)
      (cluster-quorum-verify-tx-seal := cluster-quorum-verify-tx-seal)
      (cluster-quorum-step-tx! := cluster-quorum-step-tx!)
      (cluster-quorum-telemetry := cluster-quorum-telemetry)))

(def (EnableEmmuClusterQuorumFailover (inherited :~ object?))
  (.o (:: self inherited)
      (cluster-quorum-failover := EmmuClusterQuorumFailoverExports)))
