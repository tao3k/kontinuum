;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Pure `c-ast` VPT Metal Shader Bundle (`shader-bundles-vpt.ss`):
;;;   Composes all 104 VPT kernels purely as `compiler/abi/c-ast.ss` S-exprs,
;;;   validates via `c-tree-validate!`, and unparses via `assemble-metal-unit-bundle`
;;;   — ZERO raw MSL strings, ZERO `string-append`!

(import :tao3k/kontinuum/compiler/abi/c-ast
        "./shader-bundle-core.ss"
        "./vpt-shaders/canonical-reduce.ss"
        "./vpt-shaders/amx-small-and-mixed.ss"
        "./vpt-shaders/coalesced-down-and-quant.ss"
        "./vpt-shaders/amx-medium-tiles.ss"
        "./vpt-shaders/amx-large-and-group-coalesce.ss"
        "./vpt-shaders/block-accum-float-helpers.ss"
        "./vpt-shaders/block-accum-half-helpers.ss"
        "./vpt-shaders/gemv-small-and-bucketed.ss"
        "./vpt-shaders/shared-expert-base.ss"
        "./vpt-shaders/router-softmax-and-wide-amx.ss"
        "./vpt-shaders/router-dynk-and-flash-attn.ss"
        "./vpt-shaders/rmsnorm-and-shared-wide.ss"
        "./vpt-shaders/gdn-chunked-and-amx-mid.ss"
        "./vpt-shaders/amx-narrow-and-par-bucket.ss"
        "./vpt-shaders/gdn-sweep-and-fused-router.ss"
        "./vpt-shaders/epistemic-attn-and-pyramid.ss"
        "./vpt-shaders/shuffle-amx-and-router-logits.ss"
        "./vpt-shaders/amx-ultra-wide-gate-up.ss"
        "./vpt-shaders/amx-ultra-wide-down-and-gram.ss"
        "./vpt-shaders/fwht-attn-lmhead-and-norm.ss"
        "./vpt-shaders/epistemic-router-and-ema.ss"
        "./vpt-shaders/shared-multitile-and-hist.ss"
        "./vpt-shaders/exfold-scatter-and-paired-gu.ss"
        "./vpt-shaders/zerospill-paired-down-and-shared.ss"
        "./vpt-shaders/compact-gemv-amx-and-graded-hist.ss"
        "./vpt-shaders/zerospill-energy-and-active-hist.ss"
        "./vpt-shaders/spine-emit-and-active-shared.ss"
        "./vpt-shaders/zerospill-sparse-and-fused-ffn.ss"
        "./vpt-shaders/zerospill-compact-and-gate-conv.ss")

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
