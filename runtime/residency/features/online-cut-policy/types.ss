;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +online-cut-policy)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out OnlineCutPolicyIface)
  ResidencyOnlineCutPolicyFeatureContract)

(interface OnlineCutPolicyIface
  (init-solver! st)
  (health-plan)
  (metrics))

(def ResidencyOnlineCutPolicyFeatureContract
  (make-feature-scope-contract
    'residency/online-cut-policy-feature
    'online-cut-policy
    'residency-online-cut-policy
    'residency-online-clause-cut-and-checkpoint-policy))
