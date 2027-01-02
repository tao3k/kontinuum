;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +predictive-pager)`.

(import (only-in :clan/poo/object .o object?)
        "./pager.ss")

(export EmmuKvPredictivePagerExports
        EnableEmmuKvPredictivePager)

(def EmmuKvPredictivePagerExports
  (.o (feature := 'emmu-kv-predictive-pager)
      (implementation := 'emmu-kv-actor-predictive-lookahead-pager-and-topk-refinement)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/predictive-pager/interface)
      (predictive-pager-iface := (make-predictive-pager-iface))
      (PredictivePager. := PredictivePager.)
      (benchmark! := predictive-pager-benchmark!)
      (topk-refine! := bitplane-topk-refine!)
      (contract-admitted? := predictive-5d-contract-admitted?)))

(def (EnableEmmuKvPredictivePager (inherited :~ object?))
  (.o (:: self inherited)
      (predictive-pager := EmmuKvPredictivePagerExports)))
