;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +epoch-ledger)`.

(import (only-in :clan/poo/object .o object?)
        "./ledger.ss")

(export EmmuKvEpochLedgerExports
        EnableEmmuKvEpochLedger)

(def EmmuKvEpochLedgerExports
  (.o (feature := 'emmu-kv-epoch-ledger)
      (implementation := 'emmu-kv-crash-safe-posix-atomic-monotonic-epoch-ledger)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/epoch-ledger/interface)
      (epoch-ledger-iface := (make-epoch-ledger-iface))
      (open-and-advance! := epoch-ledger-open-and-advance!)
      (commit! := epoch-ledger-commit!)
      (current := epoch-ledger-current)))

(def (EnableEmmuKvEpochLedger (inherited :~ object?))
  (.o (:: self inherited)
      (epoch-ledger := EmmuKvEpochLedgerExports)))
