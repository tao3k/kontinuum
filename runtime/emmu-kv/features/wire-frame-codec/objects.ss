;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +wire-frame-codec)`.

(import (only-in :clan/poo/object .o object?)
        "./codec.ss"
        "./fast-rpc.ss")

(export EmmuKvWireFrameCodecExports
        EnableEmmuKvWireFrameCodec)

(def EmmuKvWireFrameCodecExports
  (.o (feature := 'emmu-kv-wire-frame-codec)
      (implementation := 'emmu-kv-zero-alloc-wire-frame-and-fast-rpc-codec)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/interface)
      (wire-frame-codec-iface := (make-wire-frame-codec-iface))
      (encode-value := wire-encode-value)
      (decode-value := wire-decode-value)
      (encode-raw-slab-framed := encode-raw-slab-framed)
      (encode-health := encode-fast-rpc-health)
      (decode-body := decode-fast-rpc-body)))

(def (EnableEmmuKvWireFrameCodec (inherited :~ object?))
  (.o (:: self inherited)
      (wire-frame-codec := EmmuKvWireFrameCodecExports)))
