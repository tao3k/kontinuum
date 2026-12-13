;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Metal Shader Bundles — Group 2 (`core`):
;;;   GEMM / F16 / Decode-Fast / P3b / Q2T / Spec-Tree / P3c families
;;;   (7 `.gen.h` headers, 72 concrete kernels).
;;; Compiled AOT Actor-Fanout shader bundle module (composable with POO prototypes).

(import :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/shader-bundle-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/gemm-core-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/half-gemm-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/stratum-tile
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/decode-stage-b-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/ternary-quant-core-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/ternary-quant-core-amx-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/spec-tree-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/decode-stage-bw-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/option-interact-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/openjev-head-ast)

(export emit-gemm-bundle
        emit-f16-gemm-bundle
        emit-decode-fast-bundle
        emit-p3b-decode-bundle
        emit-q2t-bundle
        emit-spec-tree-bundle
        emit-p3c-decode-bw-bundle
        emit-idwr-bundle)

(def (emit-gemm-bundle)
  (assemble-metal-shader-bundle (emit-gemm-core-kernels) #f))

(def (emit-f16-gemm-bundle)
  (assemble-metal-shader-bundle (emit-f16-gemm-kernels) #t '("#include <metal_simdgroup_matrix>")))

(def (emit-decode-fast-bundle)
  (assemble-metal-shader-bundle (c4-tile-emit-decode-fast-kernels) #t '("#include <metal_simdgroup_matrix>")))

(def (emit-p3b-decode-bundle)
  (assemble-metal-shader-bundle (emit-p3b-decode-kernels) #t '("#include <metal_simdgroup_matrix>")))

(def (emit-q2t-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-to-q2t-repack)            "kont_msl_ptq1_to_q2t_repack")
      (cons (stage-msl-f32-to-f16-pad)                "kont_msl_f32_to_f16_pad")
      (cons (stage-msl-q2t-gemv-b1 2)                 "kont_msl_q2t_gemv_b1_nr2")
      (cons (stage-msl-q2t-gemv-b1 4)                 "kont_msl_q2t_gemv_b1_nr4")
      (cons (stage-msl-q2t-gemm-0ulp-b4)              "kont_msl_q2t_gemm_0ulp_b4")
      (cons (stage-msl-q2t-fused-swiglu-b1)           "kont_msl_q2t_fused_swiglu_b1")
      (cons (stage-msl-q2t-fused-swiglu-0ulp-b4)      "kont_msl_q2t_fused_swiglu_0ulp_b4")
      (cons (stage-msl-q2t-fused-multi-b1)            "kont_msl_q2t_fused_multi_b1")
      (cons (stage-msl-q2t-amx-8x64-dirA)             "kont_msl_q2t_amx_8x64_dirA")
      (cons (stage-msl-q2t-amx-64x64-dirA)            "kont_msl_q2t_amx_64x64_dirA")
      (cons (stage-msl-q2t-amx-1sg 1)                 "kont_msl_q2t_amx_8x16_bk64_1sg")
      (cons (stage-msl-q2t-amx-1sg 2)                 "kont_msl_q2t_amx_16x16_bk64_1sg")
      (cons (stage-msl-q2t-amx-fused-swiglu-64x32-dirA) "kont_msl_q2t_amx_fused_swiglu_64x32_dirA"))
    #t))

(def (emit-spec-tree-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ssm-conv1d-tree-depth-0ulp)    "kont_msl_ssm_conv1d_tree_depth_0ulp")
      (cons (stage-msl-ssm-deltanet-tree-depth-0ulp)  "kont_msl_ssm_deltanet_tree_depth_0ulp")
      (cons (stage-msl-gqa-rope-tree-kv-0ulp)         "kont_msl_gqa_rope_tree_kv_0ulp")
      (cons (stage-msl-gqa-tree-attend-0ulp)          "kont_msl_gqa_tree_attend_0ulp"))
    #t))

(def (emit-p3c-decode-bw-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-fused-qkv-q4-8x32)             "kont_msl_fused_qkv_q4_8x32"))
    #t))

(def (emit-idwr-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-idwr-option-interact-decide-0ulp 256) "kont_msl_idwr_option_interact_decide_0ulp")
      (cons (stage-msl-idwr-fused-gather-decide-0ulp 256)    "kont_msl_idwr_fused_gather_decide_0ulp")
      (cons (stage-msl-oj-linear-f16w-0ulp)                  "kont_msl_oj_linear_f16w_0ulp")
      (cons (stage-msl-oj-layernorm-0ulp)                    "kont_msl_oj_layernorm_0ulp")
      (cons (stage-msl-oj-mha-set-0ulp)                      "kont_msl_oj_mha_set_0ulp")
      (cons (stage-msl-oj-bilinear-softmax-0ulp)             "kont_msl_oj_bilinear_softmax_0ulp"))
    #t))
