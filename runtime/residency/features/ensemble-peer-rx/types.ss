;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +ensemble-peer-rx)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EnsemblePeerRxIface)
  ResidencyEnsemblePeerRxFeatureContract)

(interface EnsemblePeerRxIface
  (disconnect-workers total-cores vm-procs pressure-level)
  (resolve-disconnect-workers)
  (remove-eq-item target lst))

(def ResidencyEnsemblePeerRxFeatureContract
  (make-feature-scope-contract
    'residency/ensemble-peer-rx-feature
    'ensemble-peer-rx
    'residency-ensemble-peer-rx
    'residency-actor-peer-rx-direct-reply-dispatcher))
