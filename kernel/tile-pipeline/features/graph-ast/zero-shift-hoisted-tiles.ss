;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Composition Facade for 5-Backend Portable Zero-Shift Hoisted &
;;; Narrow-BN Coalesced MMA Quant-Tile Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles.ss`).
;;;
;;; Composes:
;;;   - `q4-zero-shift-and-narrow-tiles.ss`: `Q4_0` zero-shift GEMV/GLU/LM-Head + Narrow-BN MMA
;;;   - `kquant-and-q5-hoisted-tiles.ss`: `Q5_0`, `Q4_K`, `Q6_K` hoisted GEMV/GLU/MoE + Narrow FP32
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .cc)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        "./q4-zero-shift-and-narrow-tiles.ss"
        "./kquant-and-q5-hoisted-tiles.ss")

(export
  Q4ZeroShiftLinearOp.
  Q5HoistedLinearOp.
  Q4ZeroShiftGluOp.
  Q4ZeroShiftLmHeadOp.
  Q4NarrowBnLinearOp.
  Q4NarrowBnGluOp.
  Q4KHoistedLinearOp.
  Q4KHoistedGluOp.
  Q4KHoistedShexpDownOp.
  Q6KHoistedLinearOp.
  Q6KHoistedShexpDownOp.
  Q6KHoistedLmHeadOp.
  Q4KHoistedMoeDownOp.
  NarrowF32GemvOp.
  +zero-shift-hoisted-ast-catalog+
  +cbn-verify-op-catalog+
  emit-zero-shift-hoisted-tiles-ast)

(def +zero-shift-hoisted-ast-catalog+
  (append
    (list
      (.cc Q4ZeroShiftLinearOp. bm: 1 nr: 2 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftLinearOp. bm: 2 nr: 4 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftLinearOp. bm: 4 nr: 2 warps: 4 half-dot?: #t)
      (.cc Q4ZeroShiftGluOp.    bm: 1 nr: 2 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftGluOp.    bm: 2 nr: 2 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftGluOp.    bm: 4 nr: 1 warps: 4 half-dot?: #t)
      (.cc Q4ZeroShiftLmHeadOp. bm: 1 nr: 4 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftLmHeadOp. bm: 2 nr: 4 warps: 2 half-dot?: #f)
      (.cc Q4ZeroShiftLmHeadOp. bm: 4 nr: 2 warps: 4 half-dot?: #t)
      (.cc Q4NarrowBnLinearOp.  bm: 16 bk: 64 warps: 8 accum-prec: 'fp32-zero-ulp min-batch: 9 max-batch: 16)
      (.cc Q4NarrowBnGluOp.     bm: 16 bk: 64 warps: 8 accum-prec: 'fp32-zero-ulp min-batch: 9 max-batch: 16)
      (.cc Q4KHoistedLinearOp.  bm: 1 min-batch: 1 max-batch: 1)
      (.cc Q4KHoistedLinearOp.  bm: 2 min-batch: 2 max-batch: 2)
      (.cc Q4KHoistedLinearOp.  bm: 4 min-batch: 3 max-batch: 4)
      (.cc Q4KHoistedLinearOp.  bm: 8 min-batch: 5 max-batch: 8)
      (.cc Q5HoistedLinearOp.   bm: 1 min-batch: 1 max-batch: 1)
      (.cc Q5HoistedLinearOp.   bm: 2 min-batch: 2 max-batch: 2)
      (.cc Q4KHoistedGluOp.     bm: 1 min-batch: 1 max-batch: 1)
      (.cc Q4KHoistedGluOp.     bm: 2 min-batch: 2 max-batch: 2)
      (.cc Q4KHoistedGluOp.     bm: 4 min-batch: 3 max-batch: 4)
      (.cc Q4KHoistedGluOp.     bm: 8 min-batch: 5 max-batch: 8)
      (.cc Q4KHoistedShexpDownOp. bm: 1 min-batch: 1 max-batch: 1)
      (.cc Q4KHoistedShexpDownOp. bm: 2 min-batch: 2 max-batch: 2)
      (.cc Q4KHoistedShexpDownOp. bm: 4 min-batch: 3 max-batch: 4)
      (.cc Q6KHoistedLinearOp.  bm: 1 min-batch: 1 max-batch: 1)
      (.cc Q6KHoistedLinearOp.  bm: 2 min-batch: 2 max-batch: 2)
      (.cc Q6KHoistedLinearOp.  bm: 4 min-batch: 3 max-batch: 4)
      (.cc Q6KHoistedLinearOp.  bm: 8 min-batch: 5 max-batch: 8)
      (.cc Q6KHoistedShexpDownOp. bm: 1 min-batch: 1 max-batch: 1)
      (.cc Q6KHoistedShexpDownOp. bm: 2 min-batch: 2 max-batch: 2)
      (.cc Q6KHoistedShexpDownOp. bm: 4 min-batch: 3 max-batch: 4)
      (.cc Q6KHoistedLmHeadOp.  bm: 1 min-batch: 1 max-batch: 1)
      (.cc Q6KHoistedLmHeadOp.  bm: 2 min-batch: 2 max-batch: 2)
      (.cc Q6KHoistedLmHeadOp.  bm: 4 min-batch: 3 max-batch: 4)
      (.cc Q6KHoistedLmHeadOp.  bm: 8 min-batch: 5 max-batch: 8)
      Q4KHoistedMoeDownOp.
      NarrowF32GemvOp.)
    +cbn-verify-op-catalog+))

(def (emit-zero-shift-hoisted-tiles-ast (lowering MetalTileLowering.))
  (emit-tile-op-catalog-ast +zero-shift-hoisted-ast-catalog+ lowering))
