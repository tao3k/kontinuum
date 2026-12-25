;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +half-precision-kv)` (ADR-0101).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/half-precision-kv-executor)

(export EmmuHalfPrecisionKvExports
        EnableEmmuHalfPrecisionKv)

(def EmmuHalfPrecisionKvExports
  (.o (feature := 'half-precision-kv)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/half-precision-kv/interface)
      (compile-emmu-fp16-kv-2d-plan := compile-emmu-fp16-kv-2d-plan)
      (execute-emmu-fp16-kv-2d-fanout! := execute-emmu-fp16-kv-2d-fanout!)))

(def (EnableEmmuHalfPrecisionKv (inherited :~ object?))
  (.o (:: self inherited)
      (half-precision-kv := EmmuHalfPrecisionKvExports)))
