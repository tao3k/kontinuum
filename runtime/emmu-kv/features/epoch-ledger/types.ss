;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +epoch-ledger)`
;;; (`runtime/emmu-kv/features/epoch-ledger/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EpochLedgerIface)
  EmmuKvEpochLedgerFeatureContract)

(interface EpochLedgerIface
  (open-and-advance! path)
  (commit! ledger new-epoch)
  (current ledger))

(def EmmuKvEpochLedgerFeatureContract
  (make-feature-scope-contract
    'emmu-kv/epoch-ledger-feature
    'epoch-ledger
    'emmu-kv-epoch-ledger
    'emmu-kv-crash-safe-posix-atomic-monotonic-epoch-ledger
    required-export-slot: 'epoch-ledger-iface))
