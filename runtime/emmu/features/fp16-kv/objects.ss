;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +fp16-kv)` (ADR-0101).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu/fp16-kv-executor)

(export EmmuFp16KvExports
        EnableEmmuFp16Kv)

(def EmmuFp16KvExports
  (.o (feature := 'fp16-kv)
      (library := 'tao3k/kontinuum/runtime/emmu/features/fp16-kv/interface)
      (compile-emmu-fp16-kv-2d-plan := compile-emmu-fp16-kv-2d-plan)
      (execute-emmu-fp16-kv-2d-smp! := execute-emmu-fp16-kv-2d-smp!)))

(def (EnableEmmuFp16Kv (inherited :~ object?))
  (.o (:: self inherited)
      (fp16-kv := EmmuFp16KvExports)))
