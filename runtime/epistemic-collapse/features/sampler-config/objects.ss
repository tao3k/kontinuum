;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +sampler-config)`.

(import (only-in :clan/poo/object .o object?)
        "./engine.ss")

(export DecodeSamplerConfigExports
        EnableDecodeSamplerConfig)

(def DecodeSamplerConfigExports
  (.o (feature := 'decode-sampler-config)
      (implementation := 'deterministic-multimode-sampler-config-and-logprobs)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/interface)
      (sampler-config-iface := (make-sampler-config-iface))
      (validate-sampling-request := validate-sampling-request)
      (parse-sampling-params := parse-sampling-params)
      (sample-engine-batch-row! := sample-engine-batch-row!)
      (build-openai-logprobs-obj := build-openai-logprobs-obj)))

(def (EnableDecodeSamplerConfig (inherited :~ object?))
  (.o (:: self inherited)
      (sampler-config := DecodeSamplerConfigExports)))
