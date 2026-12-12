;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +int-matmul-kv)` (ADR-0102).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/int-matmul-kv-executor)

(export EmmuIntMatmulKvExports
        EnableEmmuIntMatmulKv)

(def EmmuIntMatmulKvExports
  (.o (feature := 'int-matmul-kv)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/int-matmul-kv/interface)
      (compile-emmu-int8-i8mm-kv-2d-plan := compile-emmu-int8-i8mm-kv-2d-plan)
      (quantize-emmu-int8-kv-slab! := quantize-emmu-int8-kv-slab!)
      (execute-emmu-int8-i8mm-kv-2d-fanout! := execute-emmu-int8-i8mm-kv-2d-fanout!)))

(def (EnableEmmuIntMatmulKv (inherited :~ object?))
  (.o (:: self inherited)
      (int-matmul-kv := EmmuIntMatmulKvExports)))
