;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +wire-frame-codec)`
;;; (`runtime/emmu-kv/features/wire-frame-codec/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out WireFrameCodecIface)
  EmmuKvWireFrameCodecFeatureContract)

(interface WireFrameCodecIface
  (encode-value v)
  (decode-value v)
  (encode-raw-slab-framed actor-name tag stream-id block-idx raw-bytes)
  (encode-health actor-name seqno flags)
  (decode-body peer-did buf body-len base)
  (max-frame-bytes))

(def EmmuKvWireFrameCodecFeatureContract
  (make-feature-scope-contract
    'emmu-kv/wire-frame-codec-feature
    'wire-frame-codec
    'emmu-kv-wire-frame-codec
    'emmu-kv-zero-alloc-wire-frame-and-fast-rpc-codec
    required-export-slot: 'wire-frame-codec-iface))
