;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +packstore-integrity-guard)`
;;; (`runtime/emmu-kv/features/packstore-integrity-guard/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out PackstoreIntegrityGuardIface)
  EmmuKvPackstoreIntegrityGuardFeatureContract)

(interface PackstoreIntegrityGuardIface
  (canonical-bytes doc)
  (seal-digest doc)
  (parse-strict raw-str)
  (verify-doc doc pack-stats-alist)
  (contract-admitted? emmu-native planes-disjoint manifest-sealed tamper-409 corrupt-409 gen-409
                      partial-leaks crashes auto-reh-ok reh-clusters active-ram-after
                      post-recalls post-recall-sys post-ood-after post-early-exits
                      self-heal-200 forged-seal-rej cross-leaks disk-reads native-json cli-ok
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf))

(def EmmuKvPackstoreIntegrityGuardFeatureContract
  (make-feature-scope-contract
    'emmu-kv/packstore-integrity-guard-feature
    'packstore-integrity-guard
    'emmu-kv-packstore-integrity-guard
    'emmu-kv-packstore-manifest-sha256-tamper-guard
    required-export-slot: 'packstore-integrity-guard-iface))
