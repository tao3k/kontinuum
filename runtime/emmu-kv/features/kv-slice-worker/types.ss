;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +kv-slice-worker)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out KvSliceWorkerIface)
  EmmuKvSliceWorkerFeatureContract)

(interface KvSliceWorkerIface
  (tiering-enabled?)
  (dram-pool-enabled?)
  (async-prefetch-enabled?)
  (prefetch-gate-mode)
  (slice-slabs-config)
  (set-slice-slabs-cap! cap)
  (copy-ms-per-blk)
  (record-copy-rate! blocks dt-ms)
  (mark-scan-needed!)
  (reset-stats!))

(def EmmuKvSliceWorkerFeatureContract
  (make-feature-scope-contract
    'emmu-kv/kv-slice-worker-feature
    'kv-slice-worker
    'emmu-kv-slice-worker
    'emmu-kv-bounded-slice-background-copy-worker
    required-export-slot: 'kv-slice-worker-iface))
