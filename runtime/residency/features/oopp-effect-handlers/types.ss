;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +oopp-effect-handlers)`
;;; (`runtime/residency/features/oopp-effect-handlers/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out OoppEffectHandlersIface)
  ResidencyOoppEffectHandlersFeatureContract)

(interface OoppEffectHandlersIface
  (make-exfold-handler spine-mask hot-expert-ids exfold-tbl)
  (make-audit-handler hot-expert-ids)
  (make-delta-resolver-handler reg)
  (make-epistemic-alarm-handler)
  (compute-epistemic-stats logits-f32 cand-ids-u32 cand-count row-idx)
  (compute-reverse-kl actor-f32 ref-f32 cand-count row-idx))

(def ResidencyOoppEffectHandlersFeatureContract
  (make-feature-scope-contract
    'residency/oopp-effect-handlers-feature
    'oopp-effect-handlers
    'residency-oopp-effect-handlers
    'residency-oopp-delta-strata-and-hybrid-wave-algebraic-effect-handlers
    required-export-slot: 'oopp-effect-handlers-iface))
