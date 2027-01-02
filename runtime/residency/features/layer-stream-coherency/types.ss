;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +layer-stream-coherency)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out LayerStreamCoherencyIface)
  ResidencyLayerStreamCoherencyFeatureContract)

(interface LayerStreamCoherencyIface
  (default-coord)
  (reset-default-coord!)
  (backend-supported? backend-name)
  (active-scheduler)
  (scheduler-swaps)
  (replaced-schedulers-closed))

(def ResidencyLayerStreamCoherencyFeatureContract
  (make-feature-scope-contract
    'residency/layer-stream-coherency-feature
    'layer-stream-coherency
    'residency-layer-stream-coherency
    'continuation-disjoint-layer-stream-coherency-coordinator))
