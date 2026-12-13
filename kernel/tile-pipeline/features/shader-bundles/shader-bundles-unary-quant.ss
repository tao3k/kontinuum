;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Metal Shader Bundles — Group 1 (`ptq1`):
;;;   PTQ1_0 / Looped Depth / Hybrid SSM / Q2T BM=8 families (11 `.gen.h` headers).
;;; Compiled AOT Actor-Fanout shader bundle module (composable with POO prototypes).

(import :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/shader-bundle-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-fwht
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/attention-moe-ast/qwen-hybrid-ops-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/looped-depth-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/ssm-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/hybrid-ssm-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/hybrid-ssm-dense-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/ternary-quant-tile-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-amx-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-fast-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-strict-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-roofline-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-pretrans-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-single-batch-fast-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-alg-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-amx-wide-k-ast)

(export emit-ptq1-s18-roofline-bundle
        emit-ptq1-s20-pretrans-bundle
        emit-ptq1-x3-fast-bundle
        emit-ptq1-x3-strict-bundle
        emit-looped-depth-bundle
        emit-hybrid-ssm-bundle
        emit-hybrid-ssm-27b-bundle
        emit-q2t-bm8-fast-bundle
        emit-q2t-bm8-audit-bundle
        emit-ptq1-b1-fast-bundle
        emit-ptq1-fast-bundle
        emit-ptq1-amx-bundle)

(def (emit-ptq1-s18-roofline-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-amx-clut-gemm 16 32)  "kont_msl_ptq1_amx_16x32_clut_s128")
      (cons (stage-msl-ptq1-amx-clut-gemm 32 32)  "kont_msl_ptq1_amx_32x32_clut_s128")
      (cons (stage-msl-ptq1-amx-clut-swiglu 16)   "kont_msl_ptq1_amx_swiglu_16x32_clut_s128")
      (cons (stage-msl-ptq1-amx-clut-swiglu 32)   "kont_msl_ptq1_amx_swiglu_32x32_clut_s128")
      (cons (stage-msl-ptq1-b1-nr4-gemv)          "kont_msl_ptq1_gemv_b1_tglut_4sg_nr4")
      (cons (stage-msl-ptq1-b1-nr4-swiglu)        "kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr4")
      (cons (stage-msl-ptq1-b1-nr4-multi)         "kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr4"))))

(def (emit-ptq1-s20-pretrans-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-s20-amx-8x64)         "kont_msl_ptq1_amx_8x64_k64_f32")
      (cons (stage-msl-ptq1-s20-amx-8x64-multi3)  "kont_msl_ptq1_amx_8x64_k64_multi3_f32")
      (cons (stage-msl-ptq1-s20-amx-16x64)        "kont_msl_ptq1_amx_16x64_k64_f32")
      (cons (stage-msl-ptq1-s20-amx-32x64)        "kont_msl_ptq1_amx_32x64_k64_f32")
      (cons (stage-msl-ptq1-s20-swiglu-16x64)     "kont_msl_ptq1_amx_swiglu_16x64_k64_f32")
      (cons (stage-msl-ptq1-s20-swiglu-32x64)     "kont_msl_ptq1_amx_swiglu_32x64_k64_f32"))))

(def (emit-ptq1-x3-fast-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-fast-gemm-bm 4 4 #t)   "kont_msl_ptq1_gemm_bm4_tglut_4sg_nr4")
      (cons (stage-msl-ptq1-fast-gemm-bm 8 2 #f)   "kont_msl_ptq1_gemm_bm8_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-fast-swiglu-bm 4 2 #t) "kont_msl_ptq1_fused_swiglu_bm4_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-fast-swiglu-bm 8 1 #f) "kont_msl_ptq1_fused_swiglu_bm8_tglut_4sg_nr1")
      (cons (stage-msl-ptq1-amx-mx32-gemm 1)       "kont_msl_ptq1_amx_8x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-gemm 2)       "kont_msl_ptq1_amx_16x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-gemm 3)       "kont_msl_ptq1_amx_24x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-swiglu 1)     "kont_msl_ptq1_amx_fused_swiglu_8x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-swiglu 2)     "kont_msl_ptq1_amx_fused_swiglu_16x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-swiglu 3)     "kont_msl_ptq1_amx_fused_swiglu_24x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-64x32-swiglu)      "kont_msl_ptq1_amx_fused_swiglu_64x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-64x64-gemm)        "kont_msl_ptq1_amx_64x64_tglut_dirA"))))

(def (emit-ptq1-x3-strict-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-strict-gemm 1 4)    "kont_msl_ptq1_strict_gemv_b1_tglut")
      (cons (stage-msl-ptq1-strict-gemm 4 4)    "kont_msl_ptq1_strict_gemm_bm4_tglut")
      (cons (stage-msl-ptq1-strict-gemm 8 2)    "kont_msl_ptq1_strict_gemm_bm8_tglut")
      (cons (stage-msl-ptq1-strict-gemm-tga8)   "kont_msl_ptq1_strict_gemm_tga_8sg_bm8_nr2")
      (cons (stage-msl-ptq1-strict-swiglu 1 1)  "kont_msl_ptq1_strict_swiglu_b1_tglut")
      (cons (stage-msl-ptq1-strict-swiglu 4 2)  "kont_msl_ptq1_strict_swiglu_bm4_tglut")
      (cons (stage-msl-ptq1-strict-swiglu 8 1)  "kont_msl_ptq1_strict_swiglu_bm8_tglut")
      (cons (stage-msl-ptq1-strict-multi 1 2)   "kont_msl_ptq1_strict_multi_b1_tglut")
      (cons (stage-msl-ptq1-strict-multi 4 4)   "kont_msl_ptq1_strict_multi_bm4_tglut")
      (cons (stage-msl-ptq1-strict-multi 8 2)   "kont_msl_ptq1_strict_multi_bm8_tglut"))))

(def (emit-looped-depth-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-looped-copy-f32)                   "kont_msl_looped_copy_f32")
      (cons (stage-msl-looped-matvec-seq #f)              "kont_msl_looped_matvec_f32_0ulp")
      (cons (stage-msl-looped-matvec-kpar #f)             "kont_msl_looped_matvec_kpar_f32_0ulp")
      (cons (stage-msl-looped-matvec-seq #t)              "kont_msl_looped_matvec_bf16_0ulp")
      (cons (stage-msl-looped-matvec-kpar #t)             "kont_msl_looped_matvec_kpar_bf16_gated_0ulp")
      (cons (stage-msl-looped-ws-prep)                    "kont_msl_looped_ws_prep_0ulp")
      (cons (stage-msl-looped-ws-combine)                 "kont_msl_looped_ws_combine_0ulp")
      (cons (stage-msl-looped-mixer-prep)                 "kont_msl_looped_mixer_prep_0ulp")
      (cons (stage-msl-looped-mixer-combine)              "kont_msl_looped_mixer_combine_0ulp")
      (cons (stage-msl-looped-cd-hidden)                  "kont_msl_looped_cd_hidden_0ulp")
      (cons (stage-msl-fwht-f32 5120 0)                   "kont_msl_looped_fwht_f32_0ulp")
      (cons (stage-msl-qwen35-split-qg-0ulp 256)          "kont_msl_qwen35_split_qg")
      (cons (stage-msl-qwen35-sigmoid-gate-0ulp 5120)     "kont_msl_qwen35_apply_sigmoid_gate")
      (cons (stage-msl-qwen35-gdn-v-perm-0ulp 5120)       "kont_msl_qwen35_gdn_v_perm")
      (cons (stage-msl-rmsnorm-fwht-fused 5120 0)         "kont_msl_qwen35_rmsnorm_fwht_f32_0ulp")
      (cons (stage-msl-residual-rmsnorm-fwht-fused 5120 0) "kont_msl_qwen35_residual_rmsnorm_fwht_f32_0ulp")
      (cons (stage-msl-gdn-v-perm-fwht-fused 6144 0)      "kont_msl_qwen35_gdn_v_perm_fwht_f32_0ulp")
      (cons (stage-msl-sigmoid-gate-fwht-fused 6144 0)    "kont_msl_qwen35_sigmoid_gate_fwht_f32_0ulp"))
    #t))

(def (emit-hybrid-ssm-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ssm-conv1d-chain-0ulp)         "kont_msl_ssm_conv1d_chain_0ulp")
      (cons (stage-msl-ssm-deltanet-chain-0ulp)       "kont_msl_ssm_deltanet_chain_0ulp")
      (cons (stage-msl-ssm-deltanet-chain-d128-0ulp)  "kont_msl_ssm_deltanet_chain_d128_0ulp")
      (cons (stage-msl-ssm-f32-ab-kpar-0ulp)          "kont_msl_ssm_f32_ab_kpar_0ulp"))
    #t))

(def (emit-hybrid-ssm-27b-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ssm-f32-ab-bm-0ulp 8 5120)     "kont_msl_ssm_f32_ab_bm8_0ulp")
      (cons (stage-msl-ssm-f32-ab-amx32 48 5120)      "kont_msl_ssm_f32_ab_amx32")
      (cons (stage-msl-ssm-conv1d-d4-par-0ulp 10240)  "kont_msl_ssm_conv1d_d4_par_0ulp")
      (cons (stage-msl-ssm-conv1d-d4-flush-0ulp)      "kont_msl_ssm_conv1d_d4_flush_0ulp")
      (cons (stage-msl-ssm-deltanet-chunk16-d128-amx) "kont_msl_ssm_deltanet_chunk16_d128_amx"))
    #t
    '(SsmLayerParams
      SsmAbKparParams
      ssm_resolve_src_bid
      ssm_resolve_dst_bid
      ssm_ring_target_slot
      ssm_d128_load_state
      ssm_d128_store_state
      ssm_silu
      ssm_sigmoid
      ssm_softplus)))

(def (emit-q2t-bm8-fast-bundle)
  (assemble-metal-shader-bundle
    (list (cons (stage-msl-q2t-swiglu-bm8-fast) "kont_msl_q2t_fused_swiglu_bm8_tglut_4sg_nr1"))))

(def (emit-q2t-bm8-audit-bundle)
  (assemble-metal-shader-bundle
    (list (cons (stage-msl-q2t-swiglu-bm8-audit) "kont_msl_q2t_fused_swiglu_0ulp_b8"))))

(def (emit-ptq1-b1-fast-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-q2t-b1-gemv 128 2) "kont_msl_q2t_gemv_b1_tglut_4sg_nr2")
      (cons (stage-msl-q2t-b1-gemv 64 4)  "kont_msl_q2t_gemv_b1_tglut_2sg_nr4")
      (cons (stage-msl-q2t-b1-swiglu)     "kont_msl_q2t_fused_swiglu_b1_tglut_4sg_nr4")
      (cons (stage-msl-q2t-b1-multi)      "kont_msl_q2t_fused_multi_b1_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-b1-gemv)      "kont_msl_ptq1_gemv_b1_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-b1-swiglu)    "kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-b1-multi)     "kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr2")
      (cons (stage-msl-q2t-bm4-gemm)      "kont_msl_q2t_gemm_bm4_tglut_4sg_nr2")
      (cons (stage-msl-q2t-bm4-swiglu)    "kont_msl_q2t_fused_swiglu_bm4_tglut_4sg_nr1"))))

(def (emit-ptq1-fast-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-alg-gemm 1 8 "b1")   "kont_msl_gemm_ptq1_0_fast_b1")
      (cons (stage-msl-ptq1-alg-gemm 4 2 "b4")   "kont_msl_gemm_ptq1_0_fast_b4")
      (cons (stage-msl-ptq1-alg-gemm 4 2 "b8")   "kont_msl_gemm_ptq1_0_fast_b8")
      (cons (stage-msl-ptq1-alg-swiglu 1 4 "b1") "kont_msl_ext_fused_swiglu_ptq1_0_fast_b1")
      (cons (stage-msl-ptq1-alg-swiglu 4 1 "b4") "kont_msl_ext_fused_swiglu_ptq1_0_fast_b4")
      (cons (stage-msl-ptq1-alg-swiglu 4 1 "b8") "kont_msl_ext_fused_swiglu_ptq1_0_fast_b8")
      (cons (stage-msl-ptq1-alg-multi 1 8 "b1")  "kont_msl_ext_fused_multi_ptq1_0_fast_b1")
      (cons (stage-msl-ptq1-alg-multi 4 2 "b4")  "kont_msl_ext_fused_multi_ptq1_0_fast_b4")
      (cons (stage-msl-ptq1-alg-multi 4 2 "b8")  "kont_msl_ext_fused_multi_ptq1_0_fast_b8"))
    #t))

(def (emit-ptq1-amx-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-amx-half-8x16)       "kont_msl_ptq1_amx_half_8x16")
      (cons (stage-msl-ptq1-amx-half-16x64)      "kont_msl_ptq1_amx_half_16x64")
      (cons (stage-msl-ptq1-amx-half-64x64)      "kont_msl_ptq1_amx_half_64x64")
      (cons (stage-msl-ptq1-amx-half-64x64-dirA) "kont_msl_ptq1_amx_half_64x64_dirA"))
    #t))
