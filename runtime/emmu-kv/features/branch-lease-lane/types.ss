;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +branch-lease-lane)`
;;; (`runtime/emmu-kv/features/branch-lease-lane/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out BranchLeaseLaneIface)
  EmmuKvBranchLeaseLaneFeatureContract)

(interface BranchLeaseLaneIface
  (should-probe? prompt-tokens)
  (plan-suffix total-blocks match-len)
  (open-table! n-slots)
  (close-table! t)
  (table-closed? t)
  (table-active-ops t)
  (park! t slot branch-id race-epoch park-kt min-cut-pos block-count root32)
  (mark-dirty! t slot)
  (try-local-resume! t slot cur-race-epoch)
  (cancel-race! t slot fence-epoch)
  (reclaim-expired! t now-ns)
  (stats t))

(def EmmuKvBranchLeaseLaneFeatureContract
  (make-feature-scope-contract
    'emmu-kv/branch-lease-lane-feature
    'branch-lease-lane
    'emmu-kv-branch-lease-lane
    'emmu-kv-bitemporal-merkle-prefix-and-waitfree-branch-lease-table
    required-export-slot: 'branch-lease-lane-iface))
