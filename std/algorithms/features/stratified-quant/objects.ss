;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/stratified-quant)
(export StdStratifiedQuantExports EnableStdStratifiedQuant)

(def StdStratifiedQuantExports
  (.o (feature := 'stratified-quant)
      (implementation := 'ieee754-binary16-directed-q4-q8-fp16-codec)
      (prototype := StratifiedQuantCodec.)
      (f32->f16-rn := f32->f16-rn)
      (f16->f32 := f16->f32)
      (f32->f16-down := f32->f16-down)
      (f32->f16-up := f32->f16-up)
      (head-bytes := stratified-head-bytes)
      (pack-head! := stratified-pack-head!)
      (unpack-head! := stratified-unpack-head!)))

(def (EnableStdStratifiedQuant (inherited :~ object?))
  (.o (:: self inherited)
      (stratified-quant := StdStratifiedQuantExports)))
