;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdQuantCodecsFeatureContract)

(def StdQuantCodecsFeatureContract
  (make-feature-scope-contract
    'std/algorithms/quant-codecs-feature
    'quant-codecs
    'quant-codecs
    'ieee754-fp8-mxfp4-q8-ptq1-core-math-codec
    required-export-slot: 'prototype))
