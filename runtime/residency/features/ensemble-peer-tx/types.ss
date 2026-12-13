;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +ensemble-peer-tx)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EnsemblePeerTxIface)
  ResidencyEnsemblePeerTxFeatureContract)

(interface EnsemblePeerTxIface
  (coalesce-max-frames)
  (coalesce-max-bytes)
  (scratch-cap-bytes)
  (channel? obj))

(def ResidencyEnsemblePeerTxFeatureContract
  (make-feature-scope-contract
    'residency/ensemble-peer-tx-feature
    'ensemble-peer-tx
    'residency-ensemble-peer-tx
    'residency-actor-lockfree-peer-tx-coalescing-channel))
