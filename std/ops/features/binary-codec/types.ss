;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/std/contracts/types)
(export StdOpsBinaryCodecFeatureScopeType)

(def StdOpsBinaryCodecFeatureScopeType
  (make-feature-scope-contract
    'std/ops/binary-codec-feature-scope
    'binary-codec
    'std-ops-binary-codec
    'tier1-pure-binary-cursor-codec-hash-and-tape
    required-export-slot: 'BinaryCursorOps.))
