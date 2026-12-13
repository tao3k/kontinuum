;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +kv-disk-store)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out KvDiskStoreIface)
  EmmuKvDiskStoreFeatureContract)

(interface KvDiskStoreIface
  (enabled?)
  (shutdown!)
  (set-floor-pressure-fn! fn)
  (metrics)
  (reset-stats!))

(def EmmuKvDiskStoreFeatureContract
  (make-feature-scope-contract
    'emmu-kv/kv-disk-store-feature
    'kv-disk-store
    'emmu-kv-disk-store
    'emmu-kv-content-addressed-nvme-prefix-store
    required-export-slot: 'kv-disk-store-iface))
