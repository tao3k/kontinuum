;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +ensemble-host)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EnsembleHostIface)
  ResidencyEnsembleHostFeatureContract)

(interface EnsembleHostIface
  (host-did host)
  (connected-peer-dids host)
  (host-stats host))

(def ResidencyEnsembleHostFeatureContract
  (make-feature-scope-contract
    'residency/ensemble-host-feature
    'ensemble-host
    'residency-ensemble-host
    'residency-zero-mutex-coalescing-ensemble-actor-host))
