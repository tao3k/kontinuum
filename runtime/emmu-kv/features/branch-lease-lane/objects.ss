;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +branch-lease-lane)`.

(import (only-in :clan/poo/object .o object?)
        "./lane.ss")

(export EmmuKvBranchLeaseLaneExports
        EnableEmmuKvBranchLeaseLane)

(def EmmuKvBranchLeaseLaneExports
  (.o (feature := 'emmu-kv-branch-lease-lane)
      (implementation := 'emmu-kv-bitemporal-merkle-prefix-and-waitfree-branch-lease-table)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/interface)
      (branch-lease-lane-iface := (make-branch-lease-lane-iface))
      (should-probe? := merkle-kv-should-probe?)
      (compute-chain := merkle-kv-compute-chain)
      (first-divergence := merkle-kv-first-divergence)
      (valid-prefix-len := merkle-kv-valid-prefix-len)
      (plan-suffix := merkle-kv-plan-suffix)
      (select-best-peer-idx := merkle-kv-select-best-peer-idx)
      (open-table! := open-branch-lease-table!)
      (close-table! := close-branch-lease-table!)
      (table-closed? := branch-lease-table-closed?)
      (table-active-ops := branch-lease-table-active-ops)
      (park! := branch-lease-park!)
      (mark-dirty! := branch-lease-mark-dirty!)
      (try-local-resume! := branch-lease-try-local-resume!)
      (try-steal! := branch-lease-try-steal!)
      (accept-result! := branch-lease-accept-result!)
      (cancel-race! := branch-lease-cancel-race!)
      (reclaim-expired! := branch-lease-reclaim-expired!)
      (stats := branch-lease-stats)))

(def (EnableEmmuKvBranchLeaseLane (inherited :~ object?))
  (.o (:: self inherited)
      (branch-lease-lane := EmmuKvBranchLeaseLaneExports)))
