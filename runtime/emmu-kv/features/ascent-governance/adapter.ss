;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `:std/interface` adapter for `(emmu-kv +ascent-governance)`
;;; (`runtime/emmu-kv/features/ascent-governance/adapter.ss`).

(import "./types.ss"
        "./cluster.ss"
        "./tenant-health.ss"
        "./traffic.ss")

(export make-ascent-governance-iface)

(defstruct ascent-governance-adapter () final: #t)

(defmethod {verify-cluster-rollout-drain-kw ascent-governance-adapter}
  (lambda (_self kw-args)
    (apply ascent-verify-cluster-rollout-drain kw-args)))
(defmethod {verify-cluster-snapshot-kw ascent-governance-adapter}
  (lambda (_self kw-args)
    (apply ascent-verify-cluster-snapshot kw-args)))
(defmethod {verify-tenant-auth-policy ascent-governance-adapter}
  (lambda (_self admin-tok version def-quota token-specs)
    (ascent-verify-tenant-auth-policy admin-tok version def-quota token-specs)))
(defmethod {verify-cluster-health-rebalance ascent-governance-adapter}
  (lambda (_self backend-ids ready-ids draining-ids drained-ids sleeping-ids
                 quarantined-ids recover-ready-ids fail-breached-ids forbid-last-healthy?)
    (ascent-verify-cluster-health-rebalance
      backend-ids ready-ids draining-ids drained-ids sleeping-ids
      quarantined-ids recover-ready-ids fail-breached-ids forbid-last-healthy?)))
(defmethod {verify-traffic-canary-plan ascent-governance-adapter}
  (lambda (_self backend-idxs matched-idxs draining-idxs drained-idxs
                 sleeping-idxs quarantined-idxs unhealthy-idxs
                 weight target-nonempty? sticky-pinned?)
    (ascent-verify-traffic-canary-plan
      backend-idxs matched-idxs draining-idxs drained-idxs
      sleeping-idxs quarantined-idxs unhealthy-idxs
      weight target-nonempty? sticky-pinned?)))
(defmethod {verify-traffic-admission ascent-governance-adapter}
  (lambda (_self priority has-token? cluster-inflight max-shed-inflight
                 tenant-max-rpm tenant-burst canary-weight forbid-shed-crit?)
    (ascent-verify-traffic-admission
      priority has-token? cluster-inflight max-shed-inflight
      tenant-max-rpm tenant-burst canary-weight forbid-shed-crit?)))
(defmethod {safe-fs-path? ascent-governance-adapter}
  (lambda (_self path)
    (cluster-safe-fs-path? path)))
(defmethod {safe-target-string? ascent-governance-adapter}
  (lambda (_self s)
    (traffic-safe-target-string? s)))

(def (make-ascent-governance-iface)
  (AscentGovernanceIface (make-ascent-governance-adapter)))
