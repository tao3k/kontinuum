;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +memory-governor)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out MemoryGovernorIface)
  ResidencyMemoryGovernorFeatureContract)

(interface MemoryGovernorIface
  (budget-mb)
  (hard-headroom-mb)
  (pressure-code)
  (pressure-level)
  (preempt-on-hard?)
  (admit-allowed?)
  (rolling-cold-layers)
  (reclaimable-cold-mb)
  (closed?)
  (policy-epoch)
  (policy-summary)
  (metrics st)
  (reset!))

(def ResidencyMemoryGovernorFeatureContract
  (make-feature-scope-contract
    'residency/memory-governor-feature
    'memory-governor
    'residency-memory-governor
    'residency-three-tier-unified-memory-stability-governor
    required-export-slot: 'memory-governor-iface))
