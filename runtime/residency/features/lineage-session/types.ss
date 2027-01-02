;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +lineage-session)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out LineageSessionIface)
  EmmuKvLineageSessionFeatureContract)

(interface LineageSessionIface
  (session-ledger)
  (metrics)
  (spec-options obj req-id)
  (lineage-key req)
  (publish-trajectory! req ordered-ids reason)
  (pressure-suppressions))

(def EmmuKvLineageSessionFeatureContract
  (make-feature-scope-contract
    'emmu-kv/lineage-session-feature
    'lineage-session
    'emmu-kv-lineage-session
    'emmu-kv-residency-gated-lineage-session-ledger
    required-export-slot: 'lineage-session-iface))
