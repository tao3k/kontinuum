;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Pure `c-ast` VPT Metal Shader Bundle (`shader-bundles-vpt.ss`):
;;;   Composes all 104 VPT kernels purely as `compiler/abi/c-ast.ss` S-exprs,
;;;   validates via `c-tree-validate!`, and unparses via `assemble-metal-unit-bundle`
;;;   — ZERO raw MSL strings, ZERO `string-append`!

(import :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/shader-bundle-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/canonical-reduce
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/amx-small-and-mixed
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/coalesced-down-and-quant
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/amx-medium-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/amx-large-and-group-coalesce
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/block-accum-float-helpers
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/block-accum-half-helpers
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/gemv-small-and-bucketed
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/shared-expert-base
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/router-softmax-and-wide-amx
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/router-dynk-and-flash-attn
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/rmsnorm-and-shared-wide
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/gdn-chunked-and-amx-mid
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/amx-narrow-and-par-bucket
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/gdn-sweep-and-fused-router
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/epistemic-attn-and-pyramid
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/shuffle-amx-and-router-logits
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/amx-ultra-wide-gate-up
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/amx-ultra-wide-down-and-gram
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/fwht-attn-lmhead-and-norm
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/epistemic-router-and-ema
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/shared-multitile-and-hist
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/exfold-scatter-and-paired-gu
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/zerospill-paired-down-and-shared
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/compact-gemv-amx-and-graded-hist
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/zerospill-energy-and-active-hist
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/spine-emit-and-active-shared
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/zerospill-sparse-and-fused-ffn
        :tao3k/kontinuum/kernel/tile-pipeline/features/vpt-shaders/zerospill-compact-and-gate-conv)

(export emit-vpt-moe-bundle)

(def (emit-vpt-moe-bundle)
  (let ((unit (sexpr->c-tree
                (cons 'msl-unit
                      (append
                           (emit-vpt-canonical-reduce-ast)
                           (emit-vpt-amx-small-and-mixed-ast)
                           (emit-vpt-coalesced-down-and-quant-ast)
                           (emit-vpt-amx-medium-tiles-ast)
                           (emit-vpt-amx-large-and-group-coalesce-ast)
                           (emit-vpt-block-accum-float-helpers-ast)
                           (emit-vpt-block-accum-half-helpers-ast)
                           (emit-vpt-gemv-small-and-bucketed-ast)
                           (emit-vpt-shared-expert-base-ast)
                           (emit-vpt-router-softmax-and-wide-amx-ast)
                           (emit-vpt-router-dynk-and-flash-attn-ast)
                           (emit-vpt-rmsnorm-and-shared-wide-ast)
                           (emit-vpt-gdn-chunked-and-amx-mid-ast)
                           (emit-vpt-amx-narrow-and-par-bucket-ast)
                           (emit-vpt-gdn-sweep-and-fused-router-ast)
                           (emit-vpt-epistemic-attn-and-pyramid-ast)
                           (emit-vpt-shuffle-amx-and-router-logits-ast)
                           (emit-vpt-amx-ultra-wide-gate-up-ast)
                           (emit-vpt-amx-ultra-wide-down-and-gram-ast)
                           (emit-vpt-fwht-attn-lmhead-and-norm-ast)
                           (emit-vpt-epistemic-router-and-ema-ast)
                           (emit-vpt-shared-multitile-and-hist-ast)
                           (emit-vpt-exfold-scatter-and-paired-gu-ast)
                           (emit-vpt-zerospill-paired-down-and-shared-ast)
                           (emit-vpt-compact-gemv-amx-and-graded-hist-ast)
                           (emit-vpt-zerospill-energy-and-active-hist-ast)
                           (emit-vpt-spine-emit-and-active-shared-ast)
                           (emit-vpt-zerospill-sparse-and-fused-ffn-ast)
                           (emit-vpt-zerospill-compact-and-gate-conv-ast)))
                #f)))
    (assemble-metal-unit-bundle unit 104)))
