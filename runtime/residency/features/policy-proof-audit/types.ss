;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +policy-proof-audit)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out PolicyProofAuditIface)
  ResidencyPolicyProofAuditFeatureContract)

(interface PolicyProofAuditIface
  (audit-layer-radix-receipt receipt)
  (audit-timeline-merkle-dag tl domain-tag)
  (diff-timeline-witnesses audit-a audit-b)
  (compute-sublayer-kv-dirty-range old-fp new-fp)
  (compute-swap-dirty-cone tl bundle-id new-content-fnv64 old-policy-seal domain-tag old-layer-fp new-layer-fp))

(def ResidencyPolicyProofAuditFeatureContract
  (make-feature-scope-contract
    'residency/policy-proof-audit-feature
    'policy-proof-audit
    'residency-policy-proof-audit
    'residency-merkle-dag-proof-auditor-and-dirty-cone-engine))
