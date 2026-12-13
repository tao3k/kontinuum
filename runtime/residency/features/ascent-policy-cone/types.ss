;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +ascent-policy-cone)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out AscentPolicyConeIface)
  ResidencyAscentPolicyConeFeatureContract)

(interface AscentPolicyConeIface
  (compute-dirty-cone nodes dep-edges seeds node-doms domain-tag delegations)
  (verify-dirty-cone-parity nodes dep-edges seeds node-doms domain-tag csr-dirty delegations))

(def ResidencyAscentPolicyConeFeatureContract
  (make-feature-scope-contract
    'residency/ascent-policy-cone-feature
    'ascent-policy-cone
    'residency-ascent-policy-cone
    'residency-gerbil-ascent-stratified-policy-dirty-cone-oracle))
