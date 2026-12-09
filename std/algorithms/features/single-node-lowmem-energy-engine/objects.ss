;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../single-node-lowmem-energy-engine.ss")

(export single-node-lowmem-energy-engine-feature EnableSingleNodeLowmemEnergyEngine)

(.def single-node-lowmem-energy-engine-feature
  feature: 'single-node-lowmem-energy-engine
  implementation: 'pure-gambit-zero-ffi-ceilings-16-to-18-single-node-engine
  (SingleNodeLowmemEnergyEngine. := SingleNodeLowmemEnergyEngine.)
  (keyless-chat-state-create := keyless-chat-state-create)
  (keyless-chat-fold-turn! := keyless-chat-fold-turn!)
  (keyless-chat-anchor-present? := keyless-chat-anchor-present?)
  (keyless-chat-total-ram-kib := keyless-chat-total-ram-kib)
  (lut-quant-margin-safe? := lut-quant-margin-safe?)
  (asymmetric-island-route := asymmetric-island-route)
  (ub-pingpong-stage-admit? := ub-pingpong-stage-admit?)
  (tile-backend-eval := tile-backend-eval)
  (pingpong-stream-create := pingpong-stream-create)
  (pingpong-stream-admit-write? := pingpong-stream-admit-write?)
  (pingpong-stream-advance! := pingpong-stream-advance!)
  (pingpong-fused-dequant-spill-bytes := pingpong-fused-dequant-spill-bytes))

(def (EnableSingleNodeLowmemEnergyEngine (inherited :~ object?))
  (.o (:: self inherited)
      (single-node-lowmem-energy-engine := single-node-lowmem-energy-engine-feature)))
