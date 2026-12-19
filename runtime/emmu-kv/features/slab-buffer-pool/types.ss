;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +slab-buffer-pool)`
;;; (`runtime/emmu-kv/features/slab-buffer-pool/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SlabBufferPoolIface)
  EmmuKvSlabBufferPoolFeatureContract)

(interface SlabBufferPoolIface
  (create-pool buf-bytes max-pooled prewarm)
  (acquire! pool need-bytes exact?)
  (release! pool buf)
  (stats pool)
  (create-lease pool buf len)
  (release-lease! lease))

(def EmmuKvSlabBufferPoolFeatureContract
  (make-feature-scope-contract
    'emmu-kv/slab-buffer-pool-feature
    'slab-buffer-pool
    'emmu-kv-slab-buffer-pool
    'emmu-kv-lockfree-bounded-slab-buffer-pool-and-oneshot-lease
    required-export-slot: 'slab-buffer-pool-iface))
