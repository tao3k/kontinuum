;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO types & scope contract for `Kernel.TileLang` (`kernel/tile-lang/types.ss`).

(import (only-in :clan/poo/object .cc .has? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Symbol List)
        (only-in :clan/poo/number Integer)
        (only-in "./geometry.ss"
                 tile-layout? coop-copy-plan? mma-warp-grid? register-stream-plan?
                 online-attention-plan? chunk-recurrent-plan?))

(export TileLoweringType
        TileLayoutType
        CoopCopyPlanType
        MmaWarpGridType
        RegisterStreamPlanType
        OnlineAttentionPlanType
        ChunkRecurrentPlanType
        TileLangScopeType)

;; A backend lowering prototype: any POO object carrying the `backend-id` protocol slot.
(define-type (TileLoweringType @ Type.)
  .element?: (lambda (x) (and (object? x) (.has? x backend-id))))

(define-type (TileLayoutType @ Type.)
  .element?: tile-layout?)

(define-type (CoopCopyPlanType @ Type.)
  .element?: coop-copy-plan?)

(define-type (MmaWarpGridType @ Type.)
  .element?: mma-warp-grid?)

(define-type (RegisterStreamPlanType @ Type.)
  .element?: register-stream-plan?)

(define-type (OnlineAttentionPlanType @ Type.)
  .element?: online-attention-plan?)

(define-type (ChunkRecurrentPlanType @ Type.)
  .element?: chunk-recurrent-plan?)

;; Mirrors the `exports:` shape of `TileLang` in `interface.ss` (`prototypes:` + `functions:`).
(define-type TileLangScopeType
  (.cc (Record
         prototypes:
         [(.cc (Record tile-lowering-base:   [TileLoweringType]
                       metal-tile-lowering:  [TileLoweringType]
                       cuda-tile-lowering:   [TileLoweringType]
                       rocm-tile-lowering:   [TileLoweringType]
                       ascend-tile-lowering: [TileLoweringType]
                       vulkan-tile-lowering: [TileLoweringType]))]
         functions:
         [(.cc (Record
                 make-affine-tile-layout:   [(.cc Function. inputs: [Integer Integer] optional: [Integer Integer]
                                                            outputs: [TileLayoutType])]
                 make-coop-copy-plan:       [(.cc Function. inputs: [Integer Integer Integer] optional: [Integer]
                                                            outputs: [CoopCopyPlanType])]
                 make-mma-warp-grid:        [(.cc Function. inputs: [Integer Integer Integer Integer Symbol]
                                                            optional: [Integer Integer Integer Integer]
                                                            outputs: [MmaWarpGridType])]
                 make-register-stream-plan: [(.cc Function. inputs: [Integer Integer Integer] optional: [Symbol]
                                                            outputs: [RegisterStreamPlanType])]
                 make-online-attention-plan: [(.cc Function. inputs: [Integer Integer Integer] optional: [Integer Integer]
                                                            outputs: [OnlineAttentionPlanType])]
                 make-chunk-recurrent-plan:  [(.cc Function. inputs: [Integer Integer] optional: [Integer Integer]
                                                            outputs: [ChunkRecurrentPlanType])]
                 coop-copy-plan-num-passes: [(.cc Function. inputs: [CoopCopyPlanType] outputs: [Integer])]
                 resolve-tile-lowering:     [(.cc Function. inputs: [Symbol] outputs: [TileLoweringType])]
                 all-tile-lowerings:        [(.cc Function. inputs: [] outputs: [(List TileLoweringType)])]))])
       identity: 'tile-lang/scope
       sealed: #t))
