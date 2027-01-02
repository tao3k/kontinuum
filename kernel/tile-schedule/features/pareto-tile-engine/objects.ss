;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(tile-schedule +pareto-tile-engine)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver)

(export TileScheduleParetoEngineExports
        EnableTileScheduleParetoEngine)

(def TileScheduleParetoEngineExports
  (.o (feature := 'pareto-tile-engine)
      (implementation := 'pareto-sram-occupancy-dispatch-solver)
      (library := 'tao3k/kontinuum/kernel/tile-schedule/features/pareto-tile-engine/interface)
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
      (solve-ascend-davinci-attn-island := solve-ascend-davinci-attn-island)
      (evaluate-super-affine-ieee-annihilation := evaluate-super-affine-ieee-annihilation)
      (schedule-phase-split-mimo-wave := schedule-phase-split-mimo-wave)
      (solve-mimo-dark-slot-wave-plan := solve-mimo-dark-slot-wave-plan)
      (solve-cps-megakernel-wave-plan := solve-cps-megakernel-wave-plan)
      (solve-stile-mop-operator-bundle := solve-stile-mop-operator-bundle)
      (solve-certified-superwave-dispatch-plan := solve-certified-superwave-dispatch-plan)
      (solve-persistent-layer-dispatch-plan := solve-persistent-layer-dispatch-plan)
      (solve-vsync-persistent-layer-wave-plan := solve-vsync-persistent-layer-wave-plan)
      (flush-superwave-dispatch-cache! := flush-superwave-dispatch-cache!)
      (superwave-dispatch-cache-stats := superwave-dispatch-cache-stats)
      (admit-epistemic-trace-cartridge := admit-epistemic-trace-cartridge)))

(def (EnableTileScheduleParetoEngine (inherited :~ object?))
  (.o (:: self inherited)
      (pareto-tile-engine := TileScheduleParetoEngineExports)))
