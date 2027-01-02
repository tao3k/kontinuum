;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +quant-dispatch)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./dispatch.ss")

(export make-quant-dispatch-iface
        ResidencyQuantDispatchExports
        EnableResidencyQuantDispatch)

(defstruct quant-dispatch-adapter () final: #t)
(defmethod {waves-count quant-dispatch-adapter} (lambda (_self) (fanout-quant-waves-count)))

(def (make-quant-dispatch-iface)
  (QuantDispatchIface (make-quant-dispatch-adapter)))

(def ResidencyQuantDispatchExports
  (.o (feature := 'residency-quant-dispatch)
      (implementation := 'concurrency-actor-fanout-quant-dequant-dispatch)
      (library := 'tao3k/kontinuum/runtime/residency/features/quant-dispatch/interface)
      (quant-dispatch-iface := (make-quant-dispatch-iface))
      (fanout-quant-waves-count := fanout-quant-waves-count)
      (fanout-quant-mxfp4-rows! := fanout-quant-mxfp4-rows!)
      (fanout-dequant-rows-f32! := fanout-dequant-rows-f32!)))

(def (EnableResidencyQuantDispatch (inherited :~ object?))
  (.o (:: self inherited)
      (quant-dispatch := ResidencyQuantDispatchExports)))
