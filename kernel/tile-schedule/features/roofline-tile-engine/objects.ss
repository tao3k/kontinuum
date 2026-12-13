;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-schedule +roofline-tile-engine)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver)

(export TileScheduleRooflineEngineExports
        EnableTileScheduleRooflineEngine)

(def TileScheduleRooflineEngineExports
  (.o (feature := 'roofline-tile-engine)
      (implementation := 'pareto-roofline-sram-occupancy-solver)
      (library := 'tao3k/kontinuum/kernel/tile-schedule/features/roofline-tile-engine/interface)
      (engine := UnifiedTileEngine.)
      (contract := TileEngineContract)
      (descriptor-contract := TileKernelDescriptorContract)
      (solve-tile-dispatch-plan := solve-tile-dispatch-plan)
      (solve-moe-hot-tile-name := solve-moe-hot-tile-name)
      (select-recurrent-commit-policy := select-recurrent-commit-policy)
      (profile-prefer-snap-over-ro-gdn? := profile-prefer-snap-over-ro-gdn?)
      (flush-tile-dispatch-cache! := flush-tile-dispatch-cache!)
      (compute-tile-sram-bytes := compute-tile-sram-bytes)
      (compute-live-mma-accumulators := compute-live-mma-accumulators)
      (ggml-wire-dtype->symbol := ggml-wire-dtype->symbol)
      (ascend-gqa-effective-query-rows := ascend-gqa-effective-query-rows)
      (ascend-ping-pong-ub-banks := ascend-ping-pong-ub-banks)
      (solve-ascend-davinci-attn-island := solve-ascend-davinci-attn-island)))

(def (EnableTileScheduleRooflineEngine (inherited :~ object?))
  (.o (:: self inherited)
      (roofline-tile-engine := TileScheduleRooflineEngineExports)))
