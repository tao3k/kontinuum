;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Narrow-M Verify & Closed-Set R1 Shortlist Matrix-Engine
;;; Catalog (`kernel/tile-pipeline/features/graph-ast/paired-k-verify-tiles.ss`).
;;;
;;; Single-Source-of-Truth POO Prototype Emission:
;;;   All 36 Narrow-M Verify kernels (`BM in {8,16}, BN=64/32, BK=64, 256t,
;;;   stride=68`) and 2 `ClosedSetShortlistEpilogue.` R1 kernels are lowered
;;;   directly from `+paired-k-verify-op-catalog+` and
;;;   `+paired-k-shortlist-op-catalog+` (`tile-op-prototypes.ss`), the EXACT
;;;   same prototypes consumed by `tile-dispatch-solver.ss`.
;;;   ZERO raw vendor GPU tokens across Metal, CUDA, ROCm, Ascend, and Vulkan.

(import :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes)

(export
  emit-paired-k-verify-tiles-ast
  emit-paired-k-shortlist-tiles-ast)

(def (emit-paired-k-verify-tiles-ast (L MetalTileLowering.))
  (emit-tile-op-catalog-ast +paired-k-verify-op-catalog+ L))

(def (emit-paired-k-shortlist-tiles-ast (L MetalTileLowering.))
  (emit-tile-op-catalog-ast +paired-k-shortlist-op-catalog+ L))
