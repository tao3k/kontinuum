;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +ctx-governed-wave)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/ctx-governed-wave)

(export EmmuCtxGovernedWaveExports
        EnableEmmuCtxGovernedWave)

(def EmmuCtxGovernedWaveExports
  (.o (feature := 'ctx-governed-wave)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/ctx-governed-wave/interface)
      (ctx-governed-wave-caps := ctx-governed-wave-caps)
      (emmu-has-ctx-governed-wave? := emmu-has-ctx-governed-wave?)
      (probe-live-uma-headroom := probe-live-uma-headroom)
      (valid-tenant-domain? := valid-tenant-domain?)
      (compose-effective-k-min := compose-effective-k-min)
      (make-ctx-governed-wave-policy := make-ctx-governed-wave-policy)
      (plan-ctx-governed-wave := plan-ctx-governed-wave)
      (select-governed-ema-dispatch := select-governed-ema-dispatch)
      (execute-ctx-governed-ring! := execute-ctx-governed-ring!)
      (execute-ctx-governed-full-wave! := execute-ctx-governed-full-wave!)))

(def (EnableEmmuCtxGovernedWave (inherited :~ object?))
  (.o (:: self inherited)
      (ctx-governed-wave := EmmuCtxGovernedWaveExports)))
