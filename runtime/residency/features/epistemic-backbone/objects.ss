;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +epistemic-backbone)`.

(import (only-in :clan/poo/object .o object?)
        "types.ss"
        "backbone.ss"
        "pipeline.ss")

(export EpistemicBackboneExports
        EnableEpistemicBackbone)

(def EpistemicBackboneExports
  (.o (feature := 'epistemic-execution-backbone)
      (implementation := 'twelve-engine-still-slab-lattice-algebra-fabric-and-silicon-backbone)
      (library := 'tao3k/kontinuum/runtime/residency/features/epistemic-backbone/interface)
      (engine := EpistemicExecutionBackboneEngine.)
      (pipeline := EpistemicBackbonePipeline.)
      (telemetry := EpistemicBackboneTelemetryCollector.)
      (create := epistemic-backbone-create)
      (for-runtime := epistemic-backbone-for-runtime)
      (make-iface := make-epistemic-backbone-iface)
      (run-pipeline! := run-epistemic-backbone-pipeline!)))

(def (EnableEpistemicBackbone (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-backbone := EpistemicBackboneExports)))
