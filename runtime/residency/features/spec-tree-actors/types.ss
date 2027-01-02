;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +spec-tree-actors)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SpecTreeActorsIface)
  ResidencySpecTreeActorsFeatureContract)

(interface SpecTreeActorsIface
  (default-worker-count)
  (create-frontier root-tok max-nodes)
  (frontier-node-count f)
  (atomic-append! f parent-idx tok)
  (finalize! f)
  (extract-winning-path f target-next)
  (telemetry)
  (spawn-actor-pool! n-workers)
  (stop-actor-pool! pool)
  (build-parallel! pool root-tok branches max-nodes))

(def ResidencySpecTreeActorsFeatureContract
  (make-feature-scope-contract
    'residency/spec-tree-actors-feature
    'spec-tree-actors
    'residency-spec-tree-actors
    'residency-actor-speculative-tree-frontier
    required-export-slot: 'spec-tree-actors-iface))
