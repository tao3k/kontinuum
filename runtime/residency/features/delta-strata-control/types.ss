;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +delta-strata-control)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out DeltaStrataControlIface)
  ResidencyDeltaStrataControlFeatureContract)

(interface DeltaStrataControlIface
  (make-control-plane ncap-bps require-compression?)
  (list-bundles cp)
  (telemetry-snapshot cp)
  (prometheus-text cp))

(def ResidencyDeltaStrataControlFeatureContract
  (make-feature-scope-contract
    'residency/delta-strata-control-feature
    'delta-strata-control
    'residency-delta-strata-control
    'residency-multi-tenant-peft-delta-strata-control-plane))
