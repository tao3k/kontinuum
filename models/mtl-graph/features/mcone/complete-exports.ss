;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/complete-exports
;;; Feature:   Mcone Complete POO Export Table & Yuanxu Refinement

(import (only-in :clan/poo/object .cc object?)
        "../../whitebox-repulsion-session.ss"
        "../../mcone-tree-promotion.ss"
        "../../mcone-beam-rollout.ss"
        "../../mcone-autonomous-search.ss"
        "../../mcone-zero-seed-frontier.ss"
        "./types.ss"
        "./draft.ss"
        "./scratch.ss"
        "./calibrator.ss"
        "./spine.ss"
        "./neural-spine.ss"
        "./func.ss"
        "./objects.ss"
        "./stream.ss"
        "./spacetime-unifier.ss"
        "./quaternary-cot-session.ss")

(export MconeCompleteExports
        EnableMconeCompleteFeature
        (import: "../../whitebox-repulsion-session.ss")
        (import: "../../mcone-tree-promotion.ss")
        (import: "../../mcone-beam-rollout.ss")
        (import: "../../mcone-autonomous-search.ss")
        (import: "../../mcone-zero-seed-frontier.ss")
        (import: "./types.ss")
        (import: "./draft.ss")
        (import: "./scratch.ss")
        (import: "./calibrator.ss")
        (import: "./spine.ss")
        (import: "./neural-spine.ss")
        (import: "./func.ss")
        (import: "./objects.ss")
        (import: "./stream.ss")
        (import: "./spacetime-unifier.ss")
        (import: "./quaternary-cot-session.ss"))

(def MconeCompleteExports
  (.cc MconeFeatureExports
       eval-mcone-tree!:               mtl-graph-session-eval-mcone-tree!
       eval-and-promote-mcone-tree!:   mtl-graph-session-eval-and-promote-mcone-tree!
       eval-mcone-forest!:             mtl-graph-session-eval-mcone-forest!
       eval-and-promote-mcone-forest!: mtl-graph-session-eval-and-promote-mcone-forest!
       run-beam-rollout!:              mtl-graph-session-run-mcone-beam-rollout!
       run-autonomous-search!:         mtl-graph-session-autonomous-mcone-search!
       run-zero-seed-search!:          mtl-graph-session-zero-seed-mcone-search!
       new-stream-state:               new-mcone-stream-state
       stream-reset!:                  mcone-stream-reset!
       stream-run-turn!:               mcone-stream-run-turn!
       attach-neural-spine!:           mcone-neural-spine-attach-dflash!
       spacetime-proto:                UnifiedSpeculativeSpacetimeProto.
       plan-spacetime-wave:            unified-spacetime-plan-wave
       step-spacetime!:                unified-spacetime-step!
       verify-prefix-quotient:         mcone-verify-winning-subtree-prefix-quotient
       quaternary-manifold:            mtl-graph-session-quaternary-manifold
       capture-pre-think!:             mtl-graph-session-capture-pre-think!
       compact-cot-turn!:              mtl-graph-session-compact-cot-turn!
       release-pre-think!:             mtl-graph-session-release-pre-think!))

(def (EnableMconeCompleteFeature (base :~ object?))
  (.cc base mcone: MconeCompleteExports))
