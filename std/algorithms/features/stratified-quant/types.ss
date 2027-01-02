;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))
(export StdStratifiedQuantFeatureContract)

(def StdStratifiedQuantFeatureContract
  (make-feature-scope-contract
    'std/algorithms/stratified-quant-feature
    'stratified-quant
    'stratified-quant
    'ieee754-binary16-directed-q4-q8-fp16-codec
    required-export-slot: 'prototype))
