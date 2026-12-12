;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +device-async-ffn)` (ADR-0107).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/device-async-ffn)

(export EmmuMetalAsyncFfnExports
        EnableEmmuMetalAsyncFfn)

(def EmmuMetalAsyncFfnExports
  (.o (feature := 'device-async-ffn)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/device-async-ffn/interface)
      (act-silu := +emmu-mtl-act-silu+)
      (act-geglu := +emmu-mtl-act-geglu+)
      (emmu-metal-async-ffn-available? := emmu-metal-async-ffn-available?)
      (init-emmu-metal-async-ffn-pool! := init-emmu-metal-async-ffn-pool!)
      (submit-emmu-metal-async-ffn! := submit-emmu-metal-async-ffn!)
      (await-emmu-metal-async-ffn! := await-emmu-metal-async-ffn!)
      (execute-emmu-hybrid-metal-uma-pingpong-fanout! := execute-emmu-hybrid-metal-uma-pingpong-fanout!)))

(def (EnableEmmuMetalAsyncFfn (inherited :~ object?))
  (.o (:: self inherited)
      (device-async-ffn := EmmuMetalAsyncFfnExports)))
