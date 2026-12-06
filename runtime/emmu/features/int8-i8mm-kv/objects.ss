;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +int8-i8mm-kv)` (ADR-0102).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu/int8-i8mm-kv-executor)

(export EmmuInt8I8mmKvExports
        EnableEmmuInt8I8mmKv)

(def EmmuInt8I8mmKvExports
  (.o (feature := 'int8-i8mm-kv)
      (library := 'tao3k/kontinuum/runtime/emmu/features/int8-i8mm-kv/interface)
      (compile-emmu-int8-i8mm-kv-2d-plan := compile-emmu-int8-i8mm-kv-2d-plan)
      (quantize-emmu-int8-kv-slab! := quantize-emmu-int8-kv-slab!)
      (execute-emmu-int8-i8mm-kv-2d-smp! := execute-emmu-int8-i8mm-kv-2d-smp!)))

(def (EnableEmmuInt8I8mmKv (inherited :~ object?))
  (.o (:: self inherited)
      (int8-i8mm-kv := EmmuInt8I8mmKvExports)))
