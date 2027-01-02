;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        (prefix-in "../../hash-ops.ss" h.)
        (prefix-in "../../byte-codec-ops.ss" bc.)
        (prefix-in "../../binary-cursor-ops.ss" cur.))

(export std-ops-binary-codec-feature EnableStdOpsBinaryCodec)

(.def std-ops-binary-codec-feature
  feature: 'std-ops-binary-codec
  implementation: 'tier1-pure-binary-cursor-codec-hash-and-tape
  (HashOps. := h.HashOps.)
  (ByteCodecOps. := bc.ByteCodecOps.)
  (BinaryCursorOps. := cur.BinaryCursorOps.)
  (GgufCursorOps. := cur.GgufCursorOps.)
  (GpuTapeOps. := cur.GpuTapeOps.))

(def (EnableStdOpsBinaryCodec (inherited :~ object?))
  (.o (:: self inherited)
      (binary-codec := std-ops-binary-codec-feature)))
