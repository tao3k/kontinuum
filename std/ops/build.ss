;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Std.Ops`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("fusion-syntax"
        "transform-algebra"
        "clock"
        "completion-gate"
        "atomic-cell-ops"
        "control-ops"
        "event-latch-ops"
        "runtime-paths"
        "noncrypto-hash-ops"
        "hash-ops"
        "tensor-batch-ops"
        "tensor-ops"
        "byte-codec-ops"
        "binary-cursor-ops"
        "simd-kernels"
        "features/tensor-algebra/types"
        "features/tensor-algebra/objects"
        "features/tensor-algebra/interface"
        "features/binary-codec/types"
        "features/binary-codec/objects"
        "features/binary-codec/interface"
        "features/concurrency-primitives/types"
        "features/concurrency-primitives/objects"
        "features/concurrency-primitives/interface"
        "types"
        "objects"
        "interface")))
