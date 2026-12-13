;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +kv-tiering)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out KvTieringIface)
  EmmuKvTieringFeatureContract)

(interface KvTieringIface
  (configure-dram-pool! st)
  (dram-cap st)
  (set-dram-floor-cap-bytes! cap-bytes)
  (dram-floor-cap-bytes)
  (set-host-budget-mb! budget-mb)
  (host-budget-mb)
  (hint-prefetch! st sid spine-hash producer-key)
  (drive-async-prefetches! st active)
  (offload-cold-for-headroom! st need-blocks)
  (admit-headroom-check! st req active now)
  (metrics st)
  (reset-stats!))

(def EmmuKvTieringFeatureContract
  (make-feature-scope-contract
    'emmu-kv/kv-tiering-feature
    'kv-tiering
    'emmu-kv-tiering
    'emmu-kv-two-tier-offload-prefetch-and-admission
    required-export-slot: 'kv-tiering-iface))
