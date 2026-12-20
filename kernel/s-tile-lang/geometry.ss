;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language: Unified Algebraic Tile Geometry (`kernel/s-tile-lang/geometry.ss`).
;;; Private aggregator layer of `:tao3k/kontinuum/kernel/s-tile-lang/objects`; never import directly.
;;;
;;; Aggregates the three focused, Lean-4-verified geometry sub-modules
;;; (`dev/proofs/lean/TileGeometryAlgebraSafety.lean`, Parts 1..7):
;;;   - `geometry-layout.ss` : `tile-layout`, `coop-copy-plan`
;;;   - `geometry-mma.ss`    : `mma-warp-grid`, `register-stream-plan`
;;;   - `geometry-plans.ss`  : `online-attention-plan`, `chunk-recurrent-plan`

(import "./geometry-layout.ss"
        "./geometry-mma.ss"
        "./geometry-plans.ss")

(export
  (except-out (import: "./geometry-layout.ss") %log2-exact %sym %iota-step)
  (import: "./geometry-mma.ss")
  (import: "./geometry-plans.ss"))
