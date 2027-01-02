;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +spec-tree-actors)`.

(import (only-in :clan/poo/object .o object?)
        "./actors.ss")

(export ResidencySpecTreeActorsExports
        EnableResidencySpecTreeActors)

(def ResidencySpecTreeActorsExports
  (.o (feature := 'residency-spec-tree-actors)
      (implementation := 'residency-actor-speculative-tree-frontier)
      (library := 'tao3k/kontinuum/runtime/residency/features/spec-tree-actors/interface)
      (spec-tree-actors-iface := (make-spec-tree-actors-iface))
      (spec-tree-default-worker-count := spec-tree-default-worker-count)
      (create-spec-tree-frontier := create-spec-tree-frontier)
      (spec-tree-frontier-node-count := spec-tree-frontier-node-count)
      (spec-tree-atomic-append! := spec-tree-atomic-append!)
      (spec-tree-finalize! := spec-tree-finalize!)
      (spec-tree-extract-winning-path := spec-tree-extract-winning-path)
      (spec-tree-verify-frontier! := spec-tree-verify-frontier!)
      (spec-tree-telemetry := spec-tree-telemetry)
      (spawn-spec-tree-actor-pool! := spawn-spec-tree-actor-pool!)
      (stop-spec-tree-actor-pool! := stop-spec-tree-actor-pool!)
      (build-spec-tree-parallel! := build-spec-tree-parallel!)))

(def (EnableResidencySpecTreeActors (inherited :~ object?))
  (.o (:: self inherited)
      (spec-tree-actors := ResidencySpecTreeActorsExports)))
