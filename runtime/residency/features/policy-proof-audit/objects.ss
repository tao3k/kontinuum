;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +policy-proof-audit)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./audit.ss")

(export make-policy-proof-audit-iface
        ResidencyPolicyProofAuditExports
        EnableResidencyPolicyProofAudit)

(defstruct policy-proof-audit-adapter () final: #t)
(defmethod {audit-layer-radix-receipt policy-proof-audit-adapter}
  (lambda (_self receipt)
    (audit-policy-layer-radix-receipt receipt)))
(defmethod {audit-timeline-merkle-dag policy-proof-audit-adapter}
  (lambda (_self tl domain-tag)
    (audit-policy-timeline-merkle-dag tl domain-tag: domain-tag)))
(defmethod {diff-timeline-witnesses policy-proof-audit-adapter}
  (lambda (_self audit-a audit-b)
    (diff-policy-timeline-witnesses audit-a audit-b)))
(defmethod {compute-sublayer-kv-dirty-range policy-proof-audit-adapter}
  (lambda (_self old-fp new-fp)
    (compute-sublayer-kv-dirty-range old-fp new-fp)))
(defmethod {compute-swap-dirty-cone policy-proof-audit-adapter}
  (lambda (_self tl bundle-id new-content-fnv64 old-policy-seal domain-tag old-layer-fp new-layer-fp)
    (compute-policy-swap-dirty-cone tl
                                    bundle-id: bundle-id
                                    new-content-fnv64: new-content-fnv64
                                    old-policy-seal: old-policy-seal
                                    domain-tag: domain-tag
                                    old-layer-fp: old-layer-fp
                                    new-layer-fp: new-layer-fp)))

(def (make-policy-proof-audit-iface)
  (PolicyProofAuditIface (make-policy-proof-audit-adapter)))

(def ResidencyPolicyProofAuditExports
  (.o (feature := 'residency-policy-proof-audit)
      (implementation := 'residency-merkle-dag-proof-auditor-and-dirty-cone-engine)
      (library := 'tao3k/kontinuum/runtime/residency/features/policy-proof-audit/interface)
      (policy-proof-audit-iface := (make-policy-proof-audit-iface))
      (fnv64-witness-mix := fnv64-witness-mix)
      (audit-policy-layer-radix-receipt := audit-policy-layer-radix-receipt)
      (audit-policy-timeline-merkle-dag := audit-policy-timeline-merkle-dag)
      (diff-policy-timeline-witnesses := diff-policy-timeline-witnesses)
      (compute-sublayer-kv-dirty-range := compute-sublayer-kv-dirty-range)
      (compute-policy-swap-dirty-cone := compute-policy-swap-dirty-cone)))

(def (EnableResidencyPolicyProofAudit (inherited :~ object?))
  (.o (:: self inherited)
      (policy-proof-audit := ResidencyPolicyProofAuditExports)))
