;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(oopp +block-isolated-attention)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        (prefix-in "./attention.ss" impl.))

(export OoppBlockIsolatedAttentionExports
        EnableOoppBlockIsolatedAttention)

(defstruct block-isolated-attn-obj-adapter () final: #t)
(defmethod {allows-key? block-isolated-attn-obj-adapter} (lambda (_s lay q k) (impl.allows-key? lay q k)))
(defmethod {plan-isolated-fact-chunks block-isolated-attn-obj-adapter} (lambda (_s lay sc) (impl.plan-isolated-fact-chunks lay sc)))
(defmethod {resolve-super32-bitplane-attention! block-isolated-attn-obj-adapter} (lambda (_s tbl q al tf fc) (impl.resolve-super32-bitplane-attention! tbl q al tf fc)))

(def OoppBlockIsolatedAttentionExports
  (.o (feature := 'oopp-block-isolated-attention)
      (implementation := 'oopp-block-diagonal-prefill-dual-view-gate-and-super32-bitplane-attention)
      (library := 'tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/interface)
      (block-isolated-attention-iface := (OoppBlockIsolatedAttentionIface (make-block-isolated-attn-obj-adapter)))
      (BlockIsolatedAttentionProto. := impl.BlockIsolatedAttentionProto.)
      (allows-key? := impl.allows-key?)
      (plan-isolated-fact-chunks := impl.plan-isolated-fact-chunks)
      (resolve-super32-bitplane-attention! := impl.resolve-super32-bitplane-attention!)))

(def (EnableOoppBlockIsolatedAttention (inherited :~ object?))
  (.o (:: self inherited)
      (block-isolated-attention := OoppBlockIsolatedAttentionExports)))
