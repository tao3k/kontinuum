;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +pingpong-lfu)`
;;; (`runtime/emmu-kv/features/pingpong-lfu/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out PingpongLfuIface)
  EmmuKvPingpongLfuFeatureContract)

(interface PingpongLfuIface
  (bench! exp-pg regime-sym eids n-layers l1-cap-mb sim-compute-us prewarm-regime?))

(def EmmuKvPingpongLfuFeatureContract
  (make-feature-scope-contract
    'emmu-kv/pingpong-lfu-feature
    'pingpong-lfu
    'emmu-kv-pingpong-lfu
    'emmu-kv-bounded-lfu-zipf-and-actor-double-buffered-pingpong-ring
    required-export-slot: 'pingpong-lfu-iface))
