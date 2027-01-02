;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +policy-timeline)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out PolicyTimelineIface)
  ResidencyPolicyTimelineFeatureContract)

(interface PolicyTimelineIface
  (parse-model-spec spec)
  (create-timeline))

(def ResidencyPolicyTimelineFeatureContract
  (make-feature-scope-contract
    'residency/policy-timeline-feature
    'policy-timeline
    'residency-policy-timeline
    'residency-atomic-fnv64-policy-bound-session-timeline))
