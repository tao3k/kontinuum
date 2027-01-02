;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +super-warp)` (ADR-0097).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor)

(export EmmuSuperWarpExports
        EnableEmmuSuperWarp)

(def EmmuSuperWarpExports
  (.o (feature := 'super-warp)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/super-warp/interface)
      (compile-emmu-super32-attn-plan := compile-emmu-super32-attn-plan)
      (execute-emmu-super32-attn-fanout! := execute-emmu-super32-attn-fanout!)
      (compile-emmu-batched-super32-plan := compile-emmu-batched-super32-plan)
      (execute-emmu-super32-batched-attn-fanout! := execute-emmu-super32-batched-attn-fanout!)))

(def (EnableEmmuSuperWarp (inherited :~ object?))
  (.o (:: self inherited)
      (super-warp := EmmuSuperWarpExports)))
