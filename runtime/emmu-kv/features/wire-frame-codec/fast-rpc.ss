;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Binary Fast-Lane Control RPC Entry & `:std/interface` Adapter
;;; (`runtime/emmu-kv/features/wire-frame-codec/fast-rpc.ss`).

(import "./types.ss"
        "./codec.ss"
        "./fast-rpc-wire.ss"
        "./fast-rpc-encode.ss"
        "./fast-rpc-decode.ss")

(export (import: "./fast-rpc-wire.ss")
        (import: "./fast-rpc-encode.ss")
        (import: "./fast-rpc-decode.ss")
        make-wire-frame-codec-iface)

(defstruct wire-frame-codec-adapter () final: #t)

(defmethod {encode-value wire-frame-codec-adapter}
  (lambda (_self v) (wire-encode-value v)))
(defmethod {decode-value wire-frame-codec-adapter}
  (lambda (_self v) (wire-decode-value v)))
(defmethod {encode-raw-slab-framed wire-frame-codec-adapter}
  (lambda (_self actor-name tag stream-id block-idx raw-bytes)
    (encode-raw-slab-framed actor-name tag stream-id block-idx raw-bytes)))
(defmethod {encode-health wire-frame-codec-adapter}
  (lambda (_self actor-name seqno flags)
    (encode-fast-rpc-health actor-name seqno flags)))
(defmethod {decode-body wire-frame-codec-adapter}
  (lambda (_self peer-did buf body-len base)
    (decode-fast-rpc-body peer-did buf body-len base)))
(defmethod {max-frame-bytes wire-frame-codec-adapter}
  (lambda (_self) max-wire-frame-bytes))

(def (make-wire-frame-codec-iface)
  (WireFrameCodecIface (make-wire-frame-codec-adapter)))
