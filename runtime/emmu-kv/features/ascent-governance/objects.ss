;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +ascent-governance)`.

(import (only-in :clan/poo/object .o object?)
        "./cluster.ss"
        "./tenant-health.ss"
        "./traffic.ss"
        "./adapter.ss")

(export EmmuKvAscentGovernanceExports
        EnableEmmuKvAscentGovernance)

(def EmmuKvAscentGovernanceExports
  (.o (feature := 'emmu-kv-ascent-governance)
      (implementation := 'emmu-kv-stratified-ascent-datalog-cluster-governance)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/interface)
      (ascent-governance-iface := (make-ascent-governance-iface))
      (verify-cluster-rollout-drain := ascent-verify-cluster-rollout-drain)
      (verify-cluster-snapshot := ascent-verify-cluster-snapshot)
      (verify-tenant-auth-policy := ascent-verify-tenant-auth-policy)
      (verify-cluster-health-rebalance := ascent-verify-cluster-health-rebalance)
      (verify-traffic-canary-plan := ascent-verify-traffic-canary-plan)
      (verify-traffic-admission := ascent-verify-traffic-admission)
      (safe-fs-path? := cluster-safe-fs-path?)
      (safe-target-string? := traffic-safe-target-string?)))

(def (EnableEmmuKvAscentGovernance (inherited :~ object?))
  (.o (:: self inherited)
      (ascent-governance := EmmuKvAscentGovernanceExports)))
