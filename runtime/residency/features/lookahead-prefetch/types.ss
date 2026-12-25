;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +lookahead-prefetch)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out LookaheadPrefetchIface)
  ResidencyLookaheadPrefetchFeatureContract)

(interface LookaheadPrefetchIface
  (make-coordinator n-layers max-warm-slots domain-tag policy-seal model-id)
  (register-cold-slab! coord slab)
  (start-next-wave! coord)
  (reset-cooldown! coord)
  (telemetry coord))

(def ResidencyLookaheadPrefetchFeatureContract
  (make-feature-scope-contract
    'residency/lookahead-prefetch-feature
    'lookahead-prefetch
    'residency-lookahead-prefetch
    'residency-speculative-lookahead-moe-prefetch-coordinator))
