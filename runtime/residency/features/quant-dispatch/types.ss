;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +quant-dispatch)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out QuantDispatchIface)
  ResidencyQuantDispatchFeatureContract)

(interface QuantDispatchIface
  (waves-count))

(def ResidencyQuantDispatchFeatureContract
  (make-feature-scope-contract
    'residency/quant-dispatch-feature
    'quant-dispatch
    'residency-quant-dispatch
    'concurrency-actor-fanout-quant-dequant-dispatch))
