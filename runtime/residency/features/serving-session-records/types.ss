;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +serving-session-records)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out ServingSessionRecordsIface)
  ResidencyServingSessionRecordsFeatureContract)

(interface ServingSessionRecordsIface
  (shared-prefix-len v1 v2)
  (subvector-prefix v n)
  (egress-stats)
  (egress-telemetry-snapshot)
  (ingress-telemetry-snapshot)
  (req-lifecycle-telemetry-snapshot)
  (records-telemetry-snapshot)
  (shutting-down?)
  (reset-shutdown!)
  (ingress-registry-size)
  (prefix-stratum-publish-tokens raw-tl tpb))

(def ResidencyServingSessionRecordsFeatureContract
  (make-feature-scope-contract
    'residency/serving-session-records-feature
    'serving-session-records
    'residency-serving-session-records
    'residency-lockfree-serving-session-records-and-prefix-spines
    required-export-slot: 'serving-session-records-iface))
