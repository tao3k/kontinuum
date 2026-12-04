;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NVIDIA CUDA (SM89 Ada / SM90 Hopper) Hardware & Kernel Profiles
;;; (`profiles/platforms/cuda-nvidia.ss`):
;;;   Canonical owner of all NVIDIA CUDA dispatch rules, hardware profiles, and
;;;   pure immutable kernel profile overlays (zero mutable registries, zero
;;;   imperative loaders, zero `:clan/poo/*`, AOT True-SMP ready).

(import :tao3k/kontinuum/profiles/inference-profiles/profile-records
        :tao3k/kontinuum/profiles/inference-profiles/kernel-profile)

(export +cuda-sm89-q2t-rules+
        +cuda-sm90-h100-rules+
        +ref-hw-cuda-sm89-24gb+
        +ref-hw-cuda-sm90-80gb+
        +cuda-nvidia-staged-specs+
        +kernel-profile-cuda-sm89+
        +kernel-profile-cuda-sm90+)

;; NVIDIA Ada (SM89) & Hopper (SM90): 256 regs/thread supports BM=8 Q2T, algebraic PTQ1_0,
;; Layer-4 external providers (`cuBLASLt` / `FlashInfer` under FastCommodity), Split-8/Lineage GQA,
;; and decoupled GDN state quantization (`Audit0ULP` always latches to F32 / certified 0-ULP slots).
(def +cuda-sm89-q2t-rules+
  (list
    (make-kernel-dispatch-rule 'linear       'q2t    'fast  2 65536     1 1048576  4096 #f 201 "cuda_q2t_gemm_bm8_float4")
    (make-kernel-dispatch-rule 'linear       'q2t    'audit 2 65536     1 1048576  4096 #t 202 "cuda_q2t_gemm_bm8_0ulp")
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'fast  2 65536     1 1048576  4096 #f 203 "cuda_q2t_swiglu_bm8")
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'audit 2 65536     1 1048576  4096 #t 204 "cuda_q2t_swiglu_bm8_0ulp")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'any   1 65536     1 1048576  4096 #t 206 "cuda_ptq1_alg_collapse_0ulp")
    (make-kernel-dispatch-rule 'linear       'any    'fast  8 65536   256 1048576  8192 #f 205 "cuda_ext_cublaslt_linear")
    (make-kernel-dispatch-rule 'flash-gqa    'any    'fast  8 65536     1 1048576 16384 #f 207 "cuda_ext_flashinfer_attn")
    (make-kernel-dispatch-rule 'flash-gqa    'any    'any   1 65536     1 1048576 16384 #t 208 "cuda_flash_gqa_split8_0ulp")
    (make-kernel-dispatch-rule 'lineage-gqa  'any    'any   2 65536     1 1048576 16384 #t 209 "cuda_lineage_gqa_cow_0ulp")
    (make-kernel-dispatch-rule 'deltanet-ssm 'any    'fast  1 65536     1 1048576 16384 #f 210 "cuda_ssm_gdn_q8_fast")
    (make-kernel-dispatch-rule 'deltanet-ssm 'any    'audit 1 65536     1 1048576 16384 #t 212 "cuda_ssm_gdn_f32_0ulp")
    +genesis-0ulp-kernel-rule+))

(def +cuda-sm90-h100-rules+
  (list
    (make-kernel-dispatch-rule 'linear       'q2t    'fast  1 65536     1 1048576  8192 #f 201 "cuda_sm90_q2t_gemm_bm8")
    (make-kernel-dispatch-rule 'linear       'q2t    'audit 1 65536     1 1048576  8192 #t 202 "cuda_sm90_q2t_gemm_bm8_0ulp")
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'fast  1 65536     1 1048576  8192 #f 203 "cuda_sm90_q2t_swiglu_bm8")
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'audit 1 65536     1 1048576  8192 #t 204 "cuda_sm90_q2t_swiglu_bm8_0ulp")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'any   1 65536     1 1048576  4096 #t 206 "cuda_sm90_ptq1_alg_0ulp")
    (make-kernel-dispatch-rule 'linear       'any    'fast  4 65536   256 1048576 16384 #f 205 "cuda_sm90_ext_cublaslt_fp8")
    (make-kernel-dispatch-rule 'flash-gqa    'any    'fast  4 65536     1 1048576 24576 #f 207 "cuda_sm90_ext_flashinfer_fa3")
    (make-kernel-dispatch-rule 'flash-gqa    'any    'any   1 65536     1 1048576 24576 #t 208 "cuda_sm90_flash_gqa_split8_0ulp")
    (make-kernel-dispatch-rule 'lineage-gqa  'any    'any   2 65536     1 1048576 24576 #t 209 "cuda_sm90_lineage_gqa_cow_0ulp")
    (make-kernel-dispatch-rule 'deltanet-ssm 'any    'fast  1 65536     1 1048576 24576 #f 211 "cuda_sm90_ssm_gdn_f16_fast")
    (make-kernel-dispatch-rule 'deltanet-ssm 'any    'audit 1 65536     1 1048576 24576 #t 212 "cuda_sm90_ssm_gdn_f32_0ulp")
    +genesis-0ulp-kernel-rule+))

(def +ref-hw-cuda-sm89-24gb+
  (make-hardware-profile-desc 'cuda-sm89-rtx4090-24gb 'cuda 'cuda-sm89 49152 24576 3072 512 16384 8))

(def +ref-hw-cuda-sm90-80gb+
  (make-hardware-profile-desc 'cuda-sm90-h100-80gb 'cuda 'cuda-sm90 49152 81920 16384 2048 65536 16))

(def +cuda-nvidia-staged-specs+
  (list
    (make-staged-kernel-spec 'rmsnorm-f32               'hidden 4   4   8 #f #t)
    (make-staged-kernel-spec 'residual-rmsnorm-f32      'hidden 4   4   8 #f #t)
    (make-staged-kernel-spec 'head-rmsnorm-f32          'head   32  32  8 #f #t)
    (make-staged-kernel-spec 'ptq1-gemm-bm-0ulp         'hidden 128 128 4 #f #t)
    (make-staged-kernel-spec 'ptq1-fused-swiglu-bm-0ulp 'hidden 128 128 4 #f #t)
    (make-staged-kernel-spec 'ptq1-fused-multi-bm-0ulp  'hidden 128 128 4 #f #t)
    (make-staged-kernel-spec 'q2t-gemm-bm-0ulp          'hidden 128 128 8 #f #t)
    (make-staged-kernel-spec 'q2t-fused-swiglu-bm-0ulp  'hidden 128 128 8 #f #t)
    (make-staged-kernel-spec 'qwen35-split-qg-0ulp      'head   32  32  8 #t #t)
    (make-staged-kernel-spec 'qwen35-sigmoid-gate-0ulp  'hidden 4   4   8 #t #t)
    (make-staged-kernel-spec 'qwen35-gdn-v-perm-0ulp    'hidden 4   4   8 #t #t)))

(def +kernel-profile-cuda-sm89+
  (make-kernel-profile-desc
    'cuda-sm89 'cuda 'cuda-sm89 -1 'any
    +cuda-sm89-q2t-rules+ +cuda-nvidia-staged-specs+ #f 49152))

(def +kernel-profile-cuda-sm90+
  (overlay-kernel-profile
    +kernel-profile-cuda-sm89+ 'cuda-sm90
    silicon-target: 'cuda-sm90
    replace-rules: +cuda-sm90-h100-rules+))
