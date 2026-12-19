;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +moe-strata-cache)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out MoeStrataCacheIface)
  ResidencyMoeStrataCacheFeatureContract)

(interface MoeStrataCacheIface
  (pack-word tier pins epoch)
  (word-tier w)
  (word-pins w)
  (word-epoch w)
  (current-epoch tbl)
  (prefetch-suppressions)
  (install-cache! n-layers n-routed-experts n-experts-per-tok expert-bytes)
  (wave-step! layer active-count)
  (shutdown-cache!)
  (begin-wave! tbl seed batch-tokens phase)
  (end-wave! tbl receipt aborted?)
  (reclaim-idle! tbl model reg)
  (telemetry model))

(def ResidencyMoeStrataCacheFeatureContract
  (make-feature-scope-contract
    'residency/moe-strata-cache-feature
    'moe-strata-cache
    'residency-moe-strata-cache
    'residency-lookahead-moe-strata-cache
    required-export-slot: 'moe-strata-cache-iface))
