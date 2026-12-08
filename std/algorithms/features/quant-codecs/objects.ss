;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/quant-codecs)
(export StdQuantCodecsExports EnableStdQuantCodecs)

(def StdQuantCodecsExports
  (.o (feature := 'quant-codecs)
      (implementation := 'ieee754-fp8-mxfp4-q8-ptq1-core-math-codec)
      (prototype := QuantCodecEngine.)
      (fp8-e4m3-pack := fp8-e4m3-pack)
      (fp8-e4m3-dequant := fp8-e4m3-dequant)
      (fp8-e4m3-pack-dequant! := fp8-e4m3-pack-dequant-f32!)
      (fp8-e4m3-dequant-u8! := fp8-e4m3-dequant-u8-f32!)
      (fp8-2d-block-matvec! := fp8-2d-block-matvec-f32!)
      (mxfp4-quantize-dequant! := mxfp4-quantize-dequant-f32!)
      (q8-0-kv-quantize-dequant! := q8-0-kv-quantize-dequant-f32!)
      (ptq1-quantize-dequant! := ptq1-quantize-dequant-f32!)
      (core-ops-eval! := core-ops-eval-f32!)
      (looped-cd-hidden-eval! := looped-cd-hidden-eval-f32!)))

(def (EnableStdQuantCodecs (inherited :~ object?))
  (.o (:: self inherited)
      (quant-codecs := StdQuantCodecsExports)))
