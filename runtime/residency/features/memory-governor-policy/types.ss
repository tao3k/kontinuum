;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +memory-governor-policy)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out MemoryGovernorPolicyIface)
  ResidencyMemoryGovernorPolicyFeatureContract)

(interface MemoryGovernorPolicyIface
  (policy-snapshot)
  (policy-epoch)
  (closed?)
  (pressure->thermal-cap-mw level)
  (pressure-code->string code)
  (evaluate-pressure-level true-unified-mb budget-mb soft-pct hard-pct crit-pct)
  (budget-mb)
  (pressure-code)
  (pressure-level)
  (admit-allowed?)
  (watermark-threshold-mb budget-mb pct)
  (policy-summary)
  (reset-policy-state!))

(def ResidencyMemoryGovernorPolicyFeatureContract
  (make-feature-scope-contract
    'residency/memory-governor-policy-feature
    'memory-governor-policy
    'residency-memory-governor-policy
    'residency-atomic-memory-envelope-policy
    required-export-slot: 'memory-governor-policy-iface))
