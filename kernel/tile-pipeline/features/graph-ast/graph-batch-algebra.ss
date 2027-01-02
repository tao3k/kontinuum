;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure homoiconic c-ast facade for Metal 3 B=1..64 core/EMMU-KV/router/AMX (ZERO raw MSL strings).

(import :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/batch-embed-attn
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/batch-qmm-glu-router
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/batch-router-select
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/batch-mv-wide
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/spec-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/sxhalf-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/paired-k-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/paired-k-verify-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/epistemic-super-attn-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/oopp-pyramid-conv-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-moe-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-hc-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/cegar-surgical-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/exact-lmhead-pruning-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q4k-gpu-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q4k-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q6k-linear-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-moe-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-moe-v16-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/split-k-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q4gpu-multiproj-and-postnorm-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q4gpu-wks-and-dualrate-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q4gpu-register-direct-roofline-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/ordered-spine-fused-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/mimo-dark-slot-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/eagle-ast/eagle-draft-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/dflash-block-diffusion-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/dflash-real-ckpt-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/dflash-fused-norm-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/eagle-ast/eagle-distill-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/coalesced-lmhead-mma-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/narrow-quant-decode-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-gdn-decode-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-multiquant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q3-rate-distortion-surge-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q2-dual-tier-surge-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q3q2-kmajor-mma-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-grouped-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-grouped-gemm-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/expert-grouped-moe-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/banked-gdn-mimo-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/ptq-tglut-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-router-mass-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-lookahead-confinement-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/grouped-verify-attn-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/amx-verify-gqa-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/superstage-norm-merge-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/superstage-router-gdn-tiles)

(export emit-graph-batch-core-ast)

(def (emit-graph-batch-core-ast)
  (append (emit-batch-embed-attn-ast)
          (emit-batch-qmm-glu-router-ast)
          (emit-batch-router-select-ast)
          (emit-batch-mv-wide-ast)
          (emit-spec-quant-tiles-ast)
          (emit-sxhalf-quant-tiles-ast)
          (emit-compact-amx-tiles-ast)
          (emit-paired-k-amx-tiles-ast)
          (emit-paired-k-verify-tiles-ast)
          (emit-paired-k-shortlist-tiles-ast)
          (emit-epistemic-super-attn-tiles-ast)
          (emit-oopp-pyramid-conv-tiles-ast)
          (emit-compact-moe-amx-tiles-ast)
          (emit-compact-hc-amx-tiles-ast)
          (emit-cegar-surgical-tiles-ast)
          (emit-exact-lmhead-pruning-tiles-ast)
          (emit-zero-shift-hoisted-tiles-ast)
          (emit-gpu-quant-tiles-ast)
          (emit-q4k-gpu-tiles-ast)
          (emit-kmajor-prefetch-q4k-tiles-ast)
          (emit-kmajor-prefetch-q6k-linear-tiles-ast)
          (emit-kmajor-prefetch-moe-tiles-ast)
          (emit-kmajor-prefetch-moe-v16-tiles-ast)
          (emit-split-k-quant-tiles-ast)
          (emit-q4gpu-multiproj-postnorm-tiles-ast)
          (emit-q4gpu-wks-and-dualrate-amx-tiles-ast)
          (emit-q4gpu-register-direct-roofline-tiles-ast)
          (emit-ordered-spine-fused-quant-tiles-ast)
          (emit-mimo-dark-slot-tiles-ast)
          (emit-eagle-draft-tiles-ast)
          (emit-dflash-block-diffusion-tiles-ast)
          (emit-dflash-real-ckpt-tiles-ast)
          (emit-dflash-fused-norm-tiles-ast)
          (emit-eagle-distill-tiles-ast)
          (emit-coalesced-lmhead-mma-tiles-ast)
          (emit-narrow-quant-decode-tiles-ast)
          (emit-moe-gdn-decode-tiles-ast)
          (emit-per-expert-sliced-moe-tiles-ast)
          (emit-per-expert-sliced-moe-multiquant-tiles-ast)
          (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast)
          (emit-q3-rate-distortion-surge-tiles-ast)
          (emit-q2-dual-tier-surge-tiles-ast)
          (emit-q3q2-kmajor-mma-tiles-ast)
          (emit-per-expert-sliced-moe-split-tiles-ast)
          (emit-per-expert-sliced-moe-split-grouped-tiles-ast)
          (emit-per-expert-sliced-moe-grouped-gemm-tiles-ast)
          (emit-expert-grouped-moe-tiles-ast)
          (emit-banked-gdn-mimo-tiles-ast)
          (emit-ptq-tglut-tiles-ast)
          (emit-moe-router-mass-tiles-ast)
          (emit-moe-lookahead-confinement-tiles-ast)
          (emit-grouped-verify-attn-tiles-ast)
          (emit-amx-verify-gqa-tiles-ast)
          (emit-superstage-norm-merge-tiles-ast)
          (emit-superstage-router-gdn-tiles-ast)))
