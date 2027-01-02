;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +crucible-cadence)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out CrucibleCadenceIface)
  ResidencyCrucibleCadenceFeatureContract)

(interface CrucibleCadenceIface
  (classify-regime tokens-decoded)
  (federated-backends)
  (current-coordinator))

(def ResidencyCrucibleCadenceFeatureContract
  (make-feature-scope-contract
    'residency/crucible-cadence-feature
    'crucible-cadence
    'residency-crucible-cadence
    'residency-crucible-cadence-stage-and-federated-gossip))
