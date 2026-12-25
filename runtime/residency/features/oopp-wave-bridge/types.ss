;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +oopp-wave-bridge)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out OoppWaveBridgeIface)
  ResidencyOoppWaveBridgeFeatureContract)

(interface OoppWaveBridgeIface
  (compute-cached-rmsnorm x-f32 wn-f32 b k eps)
  (make-disconnect-abort-handler client-alive?-fn abort-count-box)
  (make-hysteresis-migration-handler policy)
  (execute-guarded-wave! cfg)
  (execute-sparse-vocab! cp model-spec req-domain plan x-f32 wn-f32 eps
                         prepack-u8 w-q6k-u8 cand-ids out-cand-f32 slab-pool
                         override-mode base-calls-box))

(def ResidencyOoppWaveBridgeFeatureContract
  (make-feature-scope-contract
    'residency/oopp-wave-bridge-feature
    'oopp-wave-bridge
    'residency-oopp-wave-bridge
    'residency-zero-rollback-oopp-wave-effect-bridge
    required-export-slot: 'oopp-wave-bridge-iface))
