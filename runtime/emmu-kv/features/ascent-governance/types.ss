;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +ascent-governance)`
;;; (`runtime/emmu-kv/features/ascent-governance/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out AscentGovernanceIface)
  EmmuKvAscentGovernanceFeatureContract)

(interface AscentGovernanceIface
  (verify-cluster-rollout-drain-kw kw-args)
  (verify-cluster-snapshot-kw kw-args)
  (verify-tenant-auth-policy admin-tok version def-quota token-specs)
  (verify-cluster-health-rebalance backend-ids ready-ids draining-ids drained-ids sleeping-ids quarantined-ids recover-ready-ids fail-breached-ids forbid-last-healthy?)
  (verify-traffic-canary-plan backend-idxs matched-idxs draining-idxs drained-idxs sleeping-idxs quarantined-idxs unhealthy-idxs weight target-nonempty? sticky-pinned?)
  (verify-traffic-admission priority has-token? cluster-inflight max-shed-inflight tenant-max-rpm tenant-burst canary-weight forbid-shed-crit?)
  (safe-fs-path? path)
  (safe-target-string? s))

(def EmmuKvAscentGovernanceFeatureContract
  (make-feature-scope-contract
    'emmu-kv/ascent-governance-feature
    'ascent-governance
    'emmu-kv-ascent-governance
    'emmu-kv-stratified-ascent-datalog-cluster-governance
    required-export-slot: 'ascent-governance-iface))
