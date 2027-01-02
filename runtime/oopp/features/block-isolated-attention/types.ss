;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(oopp +block-isolated-attention)`
;;; (`runtime/oopp/features/block-isolated-attention/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out OoppBlockIsolatedAttentionIface)
  OoppBlockIsolatedAttentionFeatureContract)

(interface OoppBlockIsolatedAttentionIface
  (allows-key? lay q-pos k-pos)
  (plan-isolated-fact-chunks lay sched)
  (resolve-super32-bitplane-attention! sgpt-tbl q page-keys-alist tau-fault fault-blocks-cap))

(def OoppBlockIsolatedAttentionFeatureContract
  (make-feature-scope-contract
    'oopp/block-isolated-attention-feature
    'block-isolated-attention
    'oopp-block-isolated-attention
    'oopp-block-diagonal-prefill-dual-view-gate-and-super32-bitplane-attention
    required-export-slot: 'block-isolated-attention-iface))
