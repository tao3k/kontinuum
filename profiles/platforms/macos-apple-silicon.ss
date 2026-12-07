;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; macOS Apple Silicon (M2 Pro / M3 / M4 Metal) Hardware & Kernel Profiles
;;; (`profiles/platforms/macos-apple-silicon.ss`):
;;;   Canonical owner of all Apple Silicon Metal dispatch rules, hardware profiles,
;;;   and pure immutable kernel profile overlays (zero mutable registries, zero
;;;   imperative loaders, POO-lowered AOT True-SMP ready).

(import :clan/poo/object
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/profiles/inference/kernel-profile)

(export +apple8-m2pro-q2t-rules+
        KernelFamilySpec.
        +apple8-semantic-kernel-families+
        specialize-kernel-family
        +ref-hw-apple8-m2pro-32gb+
        +ref-hw-apple9-m4max-128gb+
        +ref-concurrency-27b-m2pro+
        +macos-apple-silicon-base-specs+
        +macos-apple-silicon-gqa-specs+
        +macos-apple-silicon-ptq1-raw-specs+
        +macos-apple-silicon-q2t-specs+
        +macos-apple-silicon-ssm-gqa-specs+
        +macos-apple-silicon-ptq1-amx-specs+
        +macos-apple-silicon-ptq1-s18-roofline-specs+
        +macos-apple-silicon-ptq1-x3-fast-specs+
        +macos-apple-silicon-vpt-amx-specs+
        +kernel-profile-apple8-base+
        +kernel-profile-apple8-gqa+
        +kernel-profile-apple8-hybrid-ssm+
        +kernel-profile-apple8-ptq1-raw+
        +kernel-profile-apple8-q2t+
        +kernel-profile-apple8-ssm-gqa+
        +kernel-profile-apple8-ptq1-amx+
        +kernel-profile-apple8-ptq1-s18-roofline+
        +kernel-profile-apple8-ptq1-x3-fast+
        +kernel-profile-apple8-vpt-amx+)

;; Empirically verified Apple M2 Pro (Apple8) Metal dispatch rules:
;;   - Fused Gate+Up+SwiGLU (2.89 GiB across 64L): NR=1 BM=8 wins in BOTH regimes.
;;   - Zero-.q2t Raw PTQ1_0 Audit0ULP TG-LUT (GEMM / SwiGLU / Fused Multi) slots 124..132.
(def +apple8-m2pro-q2t-rules+
  (list
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'fast  5     8     1 1048576  2048 #f 101 "q2t_fused_swiglu_bm8_tglut_4sg_nr1")
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'fast  2     4     1 1048576  2048 #f 102 "q2t_fused_swiglu_bm4_tglut_4sg_nr1")
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'fast  1     1     1 1048576  2048 #f 103 "q2t_fused_swiglu_b1_tglut_4sg_nr4")
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'fast 25   256     1 1048576 11264 #f 115 "q2t_amx_fused_swiglu_64x32_dirA")
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'audit 5 65536     1 1048576  2048 #t 104 "q2t_fused_swiglu_0ulp_b8")
    (make-kernel-dispatch-rule 'fused-swiglu 'q2t    'audit 2     4     1 1048576  2048 #t 105 "q2t_fused_swiglu_0ulp_b4")
    (make-kernel-dispatch-rule 'linear       'q2t    'fast  2     8     1 1048576  2048 #f 106 "q2t_gemm_bm4_tglut_4sg_nr2")
    (make-kernel-dispatch-rule 'linear       'q2t    'fast  9    24     1 1048576 16384 #f 133 "q2t_amx_16x16_bk64_1sg")
    (make-kernel-dispatch-rule 'linear       'q2t    'fast 25 65536     1 1048576 16384 #f 134 "q2t_amx_64x64_dirA")
    (make-kernel-dispatch-rule 'linear       'q2t    'audit 2 65536     1 1048576  2048 #t 108 "q2t_gemm_0ulp_b4")
    ;; Stage XV-2 (ADR-0065): Zero-.q2t Raw PTQ1_0 Audit0ULP TG-LUT (GEMM / SwiGLU / Fused Multi) + QKV Ext:
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'audit 1     1     1 1048576  2560 #t 124 "ptq1_strict_gemv_b1_tglut")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'audit 2     4     1 1048576  2560 #t 125 "ptq1_strict_gemm_bm4_tglut")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'audit 5 65536     1 1048576  2560 #t 126 "ptq1_strict_gemm_bm8_tglut")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'audit 1     1     1 1048576  2560 #t 127 "ptq1_strict_swiglu_b1_tglut")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'audit 2     4     1 1048576  2560 #t 128 "ptq1_strict_swiglu_bm4_tglut")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'audit 5 65536     1 1048576  2560 #t 129 "ptq1_strict_swiglu_bm8_tglut")
    (make-kernel-dispatch-rule 'fused-multi  'ptq1_0 'audit 1     1     1 1048576  2560 #t 130 "ptq1_strict_multi_b1_tglut")
    (make-kernel-dispatch-rule 'fused-multi  'ptq1_0 'audit 2     4     1 1048576  2560 #t 131 "ptq1_strict_multi_bm4_tglut")
    (make-kernel-dispatch-rule 'fused-multi  'ptq1_0 'audit 5 65536     1 1048576  2560 #t 132 "ptq1_strict_multi_bm8_tglut")
    (make-kernel-dispatch-rule 'fused-multi  'any    'any   1    48     1 1048576  2048 #t 135 "metal_fused_qkv_ex")
    ;; Stage X-3 / XVII-4 / XVIII-1 / XX (ADR-0061, ADR-0069, ADR-0072): Raw PTQ1_0 (1.75 bpw, zero .q2t)
    ;; Empirically Pareto-optimal full B=2..65536 coverage using K64-Split Pre-Transposed Fused-F32 TG-LUT AMX (slots 147..152):
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast  2     4     1 1048576  2560 #f 109 "ptq1_gemm_bm4_tglut_4sg_nr4")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast  5     8     1 1048576 11776 #f 147 "ptq1_amx_8x64_k64_f32")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast  9    16     1 1048576 12800 #f 148 "ptq1_amx_16x64_k64_f32")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast 17    64     1 1048576 14848 #f 149 "ptq1_amx_32x64_k64_f32")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast 65 65536     1 1048576 19968 #f 114 "ptq1_amx_64x64_tglut_dirA")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast  2     4     1 1048576  2560 #f 111 "ptq1_fused_swiglu_bm4_tglut_4sg_nr2")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast  5     8     1 1048576  2560 #f 112 "ptq1_fused_swiglu_bm8_tglut_4sg_nr1")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast  9    16     1 1048576 12800 #f 151 "ptq1_amx_swiglu_16x64_k64_f32")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast 17    64     1 1048576 14848 #f 150 "ptq1_amx_swiglu_32x64_k64_f32")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast 65 65536     1 1048576 19968 #f 113 "ptq1_amx_fused_swiglu_64x32_tglut_dirA")
    (make-kernel-dispatch-rule 'deltanet-ssm 'any    'fast 16 65536     1 1048576 16384 #f 116 "ssm_deltanet_chunk16_d128_amx")
    (make-kernel-dispatch-rule 'conv1d-ssm   'any    'any   4 65536     1 1048576  2048 #t 117 "ssm_conv1d_d4_par_0ulp")
    (make-kernel-dispatch-rule 'ssm-ab-proj  'any    'fast 96 65536     1 1048576  9216 #f 118 "ssm_f32_ab_amx32")
    (make-kernel-dispatch-rule 'ssm-ab-proj  'any    'any   2 65536     1 1048576  2048 #t 119 "ssm_f32_ab_bm8_0ulp")
    (make-kernel-dispatch-rule 'flash-gqa    'any    'fast 32 65536     1 1048576 20480 #f 120 "flash_gqa_fa2_d256")
    (make-kernel-dispatch-rule 'flash-gqa    'any    'any   3 65536     1 1048576 20480 #t 121 "flash_gqa_cow4_d256")
    (make-kernel-dispatch-rule 'lineage-gqa  'any    'fast 12 65536   512 1048576 20480 #f 122 "lineage_gqa_cascade_super32_d256")
    (make-kernel-dispatch-rule 'lineage-gqa  'any    'any   2 65536    64 1048576 20480 #t 123 "lineage_gqa_lin4_d256")
    +genesis-0ulp-kernel-rule+))

(def +ref-hw-apple8-m2pro-32gb+
  (make-hardware-profile-desc 'apple8-m2pro-32gb 'apple-metal 'apple8-m2pro 32768 32768 4096 512 8192 8))

(def +ref-hw-apple9-m4max-128gb+
  (make-hardware-profile-desc 'apple9-m4max-128gb 'apple-metal 'apple9-m3m4 32768 131072 16384 2048 32768 12))

(def +ref-concurrency-27b-m2pro+
  (make-concurrency-profile-desc
    'm2pro-27b-smp-8
    8 128 4 4 4 64 2 2 128 2 2))

(def (make-staged-specs (rows : :list)) => :list
  (map (lambda (r)
         (apply make-staged-kernel-spec r))
       rows))

(def +macos-apple-silicon-base-specs+
  (make-staged-specs
    '((rmsnorm-f32               hidden 4   4   8 #t #t)
      (residual-rmsnorm-f32      hidden 4   4   8 #t #t)
      (head-rmsnorm-f32          head   32  32  8 #t #t)
      (rmsnorm-fwht-f32          hidden 32  32  8 #t #t)
      (residual-rmsnorm-fwht-f32 hidden 32  32  8 #t #t)
      (gdn-v-perm-fwht-f32       hidden 32  32  8 #t #t)
      (sigmoid-gate-fwht-f32     hidden 32  32  8 #t #t)
      (fwht-f32                  hidden 32  32  8 #t #t)
      (q4-amx-8x64               hidden 64  64  8 #t #t))))

(def +macos-apple-silicon-gqa-specs+
  (make-staged-specs
    '((flash-gqa-s8-merge        n-heads 2  2   8 #t #t))))

(def +macos-apple-silicon-ptq1-raw-specs+
  (make-staged-specs
    '((ptq1-gemm-bm-0ulp         hidden 128 128 4 #t #t)
      (ptq1-fused-swiglu-bm-0ulp hidden 128 128 4 #t #t)
      (ptq1-fused-multi-bm-0ulp  hidden 128 128 4 #t #t))))

(def +macos-apple-silicon-q2t-specs+
  (make-staged-specs
    '((q2t-gemm-bm-0ulp          hidden 128 128 8 #t #t)
      (q2t-fused-swiglu-bm-0ulp  hidden 128 128 8 #t #t))))

;; Stage XVIII: Declarative POO-projected 27B Hybrid-SSM / Cross-Backend Qwen3.5 0-ULP specs
(def +macos-apple-silicon-ssm-gqa-specs+
  (make-staged-specs
    '((ssm-f32-ab-bm-0ulp        hidden 4   4   8 #t #t)
      (ssm-conv1d-d4-par-0ulp    hidden 4   4   4 #t #t)
      (qwen35-split-qg-0ulp      head   32  32  8 #t #t)
      (qwen35-sigmoid-gate-0ulp  hidden 4   4   8 #t #t)
      (qwen35-gdn-v-perm-0ulp    hidden 4   4   8 #t #t))))

;; Stage XVIII: Declarative POO-projected Raw PTQ1_0 Direct-A (8*MT)x32 AMX specs
(def +macos-apple-silicon-ptq1-amx-specs+
  (make-staged-specs
    '((ptq1-amx-gemm-8x32        hidden 128 128 8  #f #t)
      (ptq1-amx-gemm-16x32       hidden 128 128 16 #f #t)
      (ptq1-amx-gemm-24x32       hidden 128 128 24 #f #t)
      (ptq1-amx-swiglu-8x32      hidden 128 128 8  #f #t)
      (ptq1-amx-swiglu-16x32     hidden 128 128 16 #f #t)
      (ptq1-amx-swiglu-24x32     hidden 128 128 24 #f #t))))

;; Stage XIX (ADR-0069): Declarative POO-projected 2x-Occupancy CLUT AMX & B=1 NR=4 Roofline specs
(def +macos-apple-silicon-ptq1-s18-roofline-specs+
  (make-staged-specs
    '((ptq1-amx-gemm-16x32-clut   hidden 128 128 16 #f #t)
      (ptq1-amx-gemm-32x32-clut   hidden 128 128 32 #f #t)
      (ptq1-amx-swiglu-16x32-clut hidden 128 128 16 #f #t)
      (ptq1-amx-swiglu-32x32-clut hidden 128 128 32 #f #t)
      (ptq1-b1-gemv-nr4           hidden 128 128 1  #f #t)
      (ptq1-b1-swiglu-nr4         hidden 128 128 1  #f #t)
      (ptq1-b1-multi-nr4          hidden 128 128 1  #f #t))))

;; Stage XX: Declarative POO-projected Fast Raw PTQ1_0 Pareto KDT specs (slots 109..114)
(def +macos-apple-silicon-ptq1-x3-fast-specs+
  (make-staged-specs
    '((ptq1-gemm-bm4-tglut-nr4   hidden 128 128 4  #f #t)
      (ptq1-gemm-bm8-tglut-nr2   hidden 128 128 8  #f #t)
      (ptq1-swiglu-bm4-tglut-nr2 hidden 128 128 4  #f #t)
      (ptq1-swiglu-bm8-tglut-nr1 hidden 128 128 8  #f #t)
      (ptq1-amx-swiglu-64x32     hidden 128 128 64 #f #t)
      (ptq1-amx-gemm-64x64       hidden 128 128 64 #f #t))))

(def +kernel-profile-apple8-base+
  (make-kernel-profile-desc
    'apple8-base 'apple-metal 'apple8-m2pro -1 'any
    +apple8-m2pro-q2t-rules+ +macos-apple-silicon-base-specs+ #f 32768))

(def +kernel-profile-apple8-gqa+
  (overlay-kernel-profile
    +kernel-profile-apple8-base+ 'apple8-gqa
    extra-specs: +macos-apple-silicon-gqa-specs+
    state-kind: 0))

(def +kernel-profile-apple8-hybrid-ssm+
  (overlay-kernel-profile
    +kernel-profile-apple8-base+ 'apple8-hybrid-ssm
    extra-specs: (append +macos-apple-silicon-ptq1-raw-specs+
                         +macos-apple-silicon-q2t-specs+
                         +macos-apple-silicon-ssm-gqa-specs+
                         +macos-apple-silicon-ptq1-amx-specs+
                         +macos-apple-silicon-ptq1-s18-roofline-specs+
                         +macos-apple-silicon-ptq1-x3-fast-specs+)
    state-kind: 2
    weight-dtype: 'ptq1_0))

(def +kernel-profile-apple8-ptq1-raw+
  (overlay-kernel-profile
    +kernel-profile-apple8-base+ 'apple8-ptq1-raw
    replace-specs: +macos-apple-silicon-ptq1-raw-specs+
    state-kind: 2
    weight-dtype: 'ptq1_0
    require-audit-0ulp?: #t))

(def +kernel-profile-apple8-q2t+
  (overlay-kernel-profile
    +kernel-profile-apple8-base+ 'apple8-q2t
    replace-specs: +macos-apple-silicon-q2t-specs+
    state-kind: 2
    weight-dtype: 'q2t
    require-audit-0ulp?: #t))

(def +kernel-profile-apple8-ssm-gqa+
  (overlay-kernel-profile
    +kernel-profile-apple8-base+ 'apple8-ssm-gqa
    replace-specs: +macos-apple-silicon-ssm-gqa-specs+
    state-kind: 2
    weight-dtype: 'any
    require-audit-0ulp?: #t))

(def +kernel-profile-apple8-ptq1-amx+
  (overlay-kernel-profile
    +kernel-profile-apple8-base+ 'apple8-ptq1-amx
    replace-specs: +macos-apple-silicon-ptq1-amx-specs+
    state-kind: 2
    weight-dtype: 'ptq1_0
    require-audit-0ulp?: #f))

(def +kernel-profile-apple8-ptq1-s18-roofline+
  (overlay-kernel-profile
    +kernel-profile-apple8-base+ 'apple8-ptq1-s18-roofline
    replace-specs: +macos-apple-silicon-ptq1-s18-roofline-specs+
    state-kind: 2
    weight-dtype: 'ptq1_0
    require-audit-0ulp?: #f))

(def +kernel-profile-apple8-ptq1-x3-fast+
  (overlay-kernel-profile
    +kernel-profile-apple8-base+ 'apple8-ptq1-x3-fast
    replace-specs: +macos-apple-silicon-ptq1-x3-fast-specs+
    state-kind: 2
    weight-dtype: 'ptq1_0
    require-audit-0ulp?: #f))

;; Apple Silicon Metal 3 Open-Strata GPU VPT + Mixed-Precision AMX Kernel Profile
;; (`REQ-EMMU-30..31`, `REQ-EMMU-34..35`: FP32 K32 + FP16-Input/FP32-Acc K64 M8/M16/M32).
(def +macos-apple-silicon-vpt-amx-specs+
  (make-staged-specs
    '((vpt-amx-gate-up-mixed-8x32      hidden 32 32  8 #t #t)
      (vpt-amx-down-mixed-8x32         hidden 32 32  8 #t #t)
      (vpt-amx-gate-up-mixed-32x32     hidden 32 32 32 #t #t)
      (vpt-amx-down-mixed-32x32        hidden 32 32 32 #t #t)
      (vpt-amx-fp16-k64-gate-up-8x64   hidden 64 64  8 #f #t)
      (vpt-amx-fp16-k64-down-8x64      hidden 64 64  8 #f #t)
      (vpt-amx-fp16-k64-gate-up-16x64  hidden 64 64 16 #f #t)
      (vpt-amx-fp16-k64-down-16x64     hidden 64 64 16 #f #t)
      (vpt-amx-fp16-k64-gate-up-32x64  hidden 64 64 32 #f #t)
      (vpt-amx-fp16-k64-down-32x64     hidden 64 64 32 #f #t)
      (vpt-amx-fp16-k64-gate-up-64x64  hidden 64 64 64 #f #t)
      (vpt-amx-fp16-k64-down-64x64     hidden 64 64 64 #f #t)
      (vpt-amx-fp16-k64-mesh2d-gu-64x32 hidden 64 64 64 #f #t)
      (vpt-amx-fp16-k64-mesh2d-dn-64x32 hidden 64 64 64 #f #t)
      (vpt-gemv-fp16-gu-m4              hidden 64 64  4 #f #t)
      (vpt-gemv-fp16-dn-m4              hidden 64 64  4 #f #t)
      (vpt-gemv-sw8-blk32-gu            hidden 64 64  4 #f #t)
      (vpt-gemv-sw8-blk32-dn            hidden 64 64  4 #f #t)
      (vpt-router-topk-softmax          hidden 64 64 64 #t #t)
      (vpt-rmsnorm-shgate               hidden  4  4 64 #t #t)
      (vpt-shared-expert-q8-q4          hidden 64 64 64 #f #t)
      (vpt-fused-ffn-reduce-residual    hidden  4  4 64 #t #t)
      (vpt-amx-ws128-2bar-gu            hidden 32 32 128 #f #t)
      (vpt-amx-ws128-2bar-dn            hidden 32 32 128 #f #t)
      (vpt-concurrent-full-ffn-dynk     hidden 32 32 128 #f #t)
      (vpt-super32-flash-attn           hidden 32 32 512 #t #t)
      (vpt-shared-expert-ws128-2bar     hidden 32 32 128 #f #t)
      (vpt-unified-transformer-cb       hidden 32 32 256 #f #t)
      (vpt-gdn-chunked-wy-gpu           hidden 32 32  32 #t #t)
      (vpt-amx-ws64-2bar-gu-dn          hidden 32 32  64 #f #t)
      (vpt-hybrid-single-cb-overlap     hidden 32 32 256 #f #t)
      (vpt-gdn-halfcore-split           hidden 32 32  32 #t #t)
      (vpt-router-dynk-coalesce-fused   hidden 32 32 256 #t #t)
      (vpt-amx-ws16-2bar-gu-dn          hidden 32 32  16 #f #t)
      (vpt-super32-epistemic-head-role  hidden 32 32 512 #t #t)
      (vpt-oopp-pyramid-compactor       hidden  4  4 512 #t #t)
      (vpt-router-dynk-exfold-b512      hidden 32 32 512 #t #t)
      (vpt-gdn-4sg-parallel-delta       hidden 32 32  32 #t #t)
      (vpt-amx-ws256-2bar-gu-dn         hidden 32 32 256 #f #t)
      (vpt-gdn-gram-amx-f32             hidden 32 32  32 #t #t)
      (vpt-fwht-1bit-attn-d256          hidden 32 32 512 #t #t)
      (vpt-sparse-lm-head-q4            hidden 32 32 512 #t #t)
      (vpt-fused-reduce-next-rmsnorm    hidden 32 32 512 #t #t)
      (vpt-router-logits-amx-m64-h      hidden 64 64  64 #f #t)
      (vpt-router-weight-stationary     hidden 32 32 128 #f #t)
      (vpt-oopp-superwave-compactor     hidden 32 32 1024 #f #t)
      (vpt-hetero-pcore-gpu-pingpong    hidden 32 32 1024 #t #t)
      (vpt-async-cb-overlapped-pipeline hidden 32 32 1024 #t #t)
      (vpt-tdp-ecore-paced-hetero       hidden 32 32 1024 #t #t)
      (vpt-epistemic-bypass-coalesce    hidden 32 32 1024 #t #t)
      (vpt-online-exfold-slc-centroid   hidden 32 32 1024 #t #t)
      (vpt-gpu-coalesce-indirect        hidden  4  4 64 #t #t)
      (vpt-gpu-coalesce-bucketed        hidden  4  4 64 #t #t)
      (vpt-megawave-slc-serpentine      hidden 32 32 256 #t #t)
      (vpt-megawave-pyramid-radix       hidden 32 32 256 #t #t)
      (vpt-tiered-mixed-precision-ring  hidden 32 32 256 #t #t)
      (vpt-cold-migration-decoupled-dag hidden 32 32 256 #t #t)
      (vpt-parallel-coalesce-zerospill  hidden 64 64  64 #t #t)
      (vpt-convergence-skip-compact-act hidden 64 64  64 #t #t)
      (vpt-active-shared-ctx-governor   hidden 64 64  64 #t #t)
      (vpt-conv-pyramid-gate-compact    hidden 64 64  64 #t #t)
      (vpt-canonical-reduce             hidden  4  4  8 #t #t))))

;; Semantic Parameterized POO Kernel-Family Registry (`REQ-EMMU-61`):
;; Eliminates hardcoded numeric suffixes from capability names by declaring
;; tile geometry, SRAM cap, batch ceiling, and TDP QoS tier as extensible POO slots.
(.def KernelFamilySpec.
  family-id: 'abstract-kernel-family
  tile-m: 32
  tile-n: 32
  tile-k: 32
  max-batch: 1024
  sram-bytes: 0
  sram-cap-bytes: 16384
  tdp-qos-tier: 'efficiency-background
  .valid?:
    (lambda (spec)
      (and (> (.@ spec tile-m) 0) (> (.@ spec tile-n) 0) (> (.@ spec tile-k) 0)
           (<= (.@ spec sram-bytes) (.@ spec sram-cap-bytes))
           (>= (.@ spec max-batch) (.@ spec tile-m)))))

(def (specialize-kernel-family (base KernelFamilySpec.)
                               family-id: (fid #f)
                               tile-m: (tm #f) tile-n: (tn #f) tile-k: (tk #f)
                               max-batch: (mb #f) sram-bytes: (sb #f)
                               sram-cap-bytes: (sc #f) tdp-qos-tier: (qt #f))
  (let ((sp (.cc base
                 family-id: (or fid (.@ base family-id))
                 tile-m: (or tm (.@ base tile-m))
                 tile-n: (or tn (.@ base tile-n))
                 tile-k: (or tk (.@ base tile-k))
                 max-batch: (or mb (.@ base max-batch))
                 sram-bytes: (or sb (.@ base sram-bytes))
                 sram-cap-bytes: (or sc (.@ base sram-cap-bytes))
                 tdp-qos-tier: (or qt (.@ base tdp-qos-tier)))))
    (unless (.call KernelFamilySpec. .valid? sp)
      (error "Invalid KernelFamilySpec specialization" sp))
    sp))

(def +apple8-semantic-kernel-families+
  (list
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-weight-stationary-moe-gu tile-m: 128 tile-n: 32 tile-k: 32 max-batch: 1024 sram-bytes: 15360)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-weight-stationary-moe-dn tile-m: 128 tile-n: 64 tile-k: 32 max-batch: 1024 sram-bytes: 15872)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-router-weight-stationary tile-m: 128 tile-n: 32 tile-k: 32 max-batch: 1024 sram-bytes: 12800)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-oopp-superwave-compactor tile-m: 256 tile-n: 4 tile-k: 4 max-batch: 1024 sram-bytes: 12288)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-fused-reduce-next-rmsnorm tile-m: 256 tile-n: 4 tile-k: 32 max-batch: 1024 sram-bytes: 160)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-epistemic-super32-attention tile-m: 32 tile-n: 32 tile-k: 32 max-batch: 1024 sram-bytes: 14336)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-chunked-wy-gdn-recurrence tile-m: 32 tile-n: 32 tile-k: 32 max-batch: 32 sram-bytes: 12800)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-hetero-tdp-paced-pipeline tile-m: 128 tile-n: 32 tile-k: 32 max-batch: 1024 sram-bytes: 12800
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-router-epistemic-bypass-coalesce tile-m: 256 tile-n: 32 tile-k: 32 max-batch: 1024 sram-bytes: 12376
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-online-exfold-slc-centroid tile-m: 128 tile-n: 32 tile-k: 32 max-batch: 1024 sram-bytes: 2080
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-megawave-slc-serpentine tile-m: 256 tile-n: 64 tile-k: 32 max-batch: 4096 sram-bytes: 12380
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-megawave-pyramid-radix tile-m: 256 tile-n: 32 tile-k: 32 max-batch: 4096 sram-bytes: 2112
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-tiered-mixed-precision-ring tile-m: 256 tile-n: 64 tile-k: 32 max-batch: 4096 sram-bytes: 15360
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-cold-migration-decoupled-dag tile-m: 256 tile-n: 64 tile-k: 32 max-batch: 4096 sram-bytes: 15360
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-parallel-coalesce-zerospill tile-m: 64 tile-n: 64 tile-k: 64 max-batch: 4096 sram-bytes: 16384
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-convergence-skip-compact-act tile-m: 64 tile-n: 64 tile-k: 64 max-batch: 4096 sram-bytes: 256
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-graded-k-block-sparse tile-m: 64 tile-n: 64 tile-k: 64 max-batch: 4096 sram-bytes: 16384
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-active-shared-ctx-governor tile-m: 64 tile-n: 64 tile-k: 64 max-batch: 4096 sram-bytes: 16384
      tdp-qos-tier: 'efficiency-background)
    (specialize-kernel-family KernelFamilySpec.
      family-id: 'vpt-conv-pyramid-gate-compact tile-m: 64 tile-n: 64 tile-k: 64 max-batch: 4096 sram-bytes: 16384
      tdp-qos-tier: 'efficiency-background)))

(def +kernel-profile-apple8-vpt-amx+
  (overlay-kernel-profile
    +kernel-profile-apple8-base+ 'apple8-vpt-amx
    extra-specs: +macos-apple-silicon-vpt-amx-specs+
    state-kind: 2
    weight-dtype: 'any
    require-audit-0ulp?: #t))
