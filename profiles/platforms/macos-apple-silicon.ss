;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; macOS Apple Silicon (M2 Pro / M3 / M4 Metal) Hardware & Kernel Profiles
;;; (`profiles/platforms/macos-apple-silicon.ss`):
;;;   Canonical owner of all Apple Silicon Metal dispatch rules, hardware profiles,
;;;   and pure immutable kernel profile overlays (zero mutable registries, zero
;;;   imperative loaders, zero `:clan/poo/*`, AOT True-SMP ready).

(import :tao3k/kontinuum/profiles/inference-profiles/profile-records
        :tao3k/kontinuum/profiles/inference-profiles/concurrency-core
        :tao3k/kontinuum/profiles/inference-profiles/kernel-profile)

(export +apple8-m2pro-q2t-rules+
        +ref-hw-apple8-m2pro-32gb+
        +ref-hw-apple9-m4max-128gb+
        +ref-concurrency-27b-m2pro+
        +macos-apple-silicon-base-specs+
        +macos-apple-silicon-gqa-specs+
        +macos-apple-silicon-ptq1-raw-specs+
        +macos-apple-silicon-q2t-specs+
        +kernel-profile-apple8-base+
        +kernel-profile-apple8-gqa+
        +kernel-profile-apple8-hybrid-ssm+
        +kernel-profile-apple8-ptq1-raw+
        +kernel-profile-apple8-q2t+)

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
    ;; Stage X-3 / XVII-4: Raw PTQ1_0 (1.75 bpw, zero .q2t) Pareto-calibrated Metal KDT rules
    ;; (B=2..4/9..12 -> BM4_NR4/NR2; B=5..7 -> BM8; B=8 -> 8x32 AMX; B=13..16 -> 16x32 AMX; B=17..24 -> 24x32 AMX):
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast  2     4     1 1048576  2560 #f 109 "ptq1_gemm_bm4_tglut_4sg_nr4")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast  5     7     1 1048576  2560 #f 110 "ptq1_gemm_bm8_tglut_4sg_nr2")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast  8     8     1 1048576 11264 #f 136 "ptq1_amx_8x32_tglut_dirA")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast  9    12     1 1048576  2560 #f 109 "ptq1_gemm_bm4_tglut_4sg_nr4")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast 13    16     1 1048576 11264 #f 137 "ptq1_amx_16x32_tglut_dirA")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast 17    24     1 1048576 11264 #f 138 "ptq1_amx_24x32_tglut_dirA")
    (make-kernel-dispatch-rule 'linear       'ptq1_0 'fast 25 65536     1 1048576 19968 #f 114 "ptq1_amx_64x64_tglut_dirA")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast  2     4     1 1048576  2560 #f 111 "ptq1_fused_swiglu_bm4_tglut_4sg_nr2")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast  5     7     1 1048576  2560 #f 112 "ptq1_fused_swiglu_bm8_tglut_4sg_nr1")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast  8     8     1 1048576 19968 #f 139 "ptq1_amx_fused_swiglu_8x32_tglut_dirA")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast  9    12     1 1048576  2560 #f 111 "ptq1_fused_swiglu_bm4_tglut_4sg_nr2")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast 13    16     1 1048576 19968 #f 140 "ptq1_amx_fused_swiglu_16x32_tglut_dirA")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast 17    24     1 1048576 19968 #f 141 "ptq1_amx_fused_swiglu_24x32_tglut_dirA")
    (make-kernel-dispatch-rule 'fused-swiglu 'ptq1_0 'fast 25    96     1 1048576 19968 #f 113 "ptq1_amx_fused_swiglu_64x32_tglut_dirA")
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

(def +macos-apple-silicon-base-specs+
  (list
    (make-staged-kernel-spec 'rmsnorm-f32               'hidden 4   4   8 #t #t)
    (make-staged-kernel-spec 'residual-rmsnorm-f32      'hidden 4   4   8 #t #t)
    (make-staged-kernel-spec 'head-rmsnorm-f32          'head   32  32  8 #t #t)
    (make-staged-kernel-spec 'rmsnorm-fwht-f32          'hidden 32  32  8 #t #t)
    (make-staged-kernel-spec 'residual-rmsnorm-fwht-f32 'hidden 32  32  8 #t #t)
    (make-staged-kernel-spec 'gdn-v-perm-fwht-f32       'hidden 32  32  8 #t #t)
    (make-staged-kernel-spec 'sigmoid-gate-fwht-f32     'hidden 32  32  8 #t #t)
    (make-staged-kernel-spec 'fwht-f32                  'hidden 32  32  8 #t #t)
    (make-staged-kernel-spec 'q4-amx-8x64               'hidden 64  64  8 #t #t)))

(def +macos-apple-silicon-gqa-specs+
  (list
    (make-staged-kernel-spec 'flash-gqa-s8-merge        'n-heads 2  2   8 #t #t)))

(def +macos-apple-silicon-ptq1-raw-specs+
  (list
    (make-staged-kernel-spec 'ptq1-gemm-bm-0ulp         'hidden 128 128 4 #t #t)
    (make-staged-kernel-spec 'ptq1-fused-swiglu-bm-0ulp 'hidden 128 128 4 #t #t)
    (make-staged-kernel-spec 'ptq1-fused-multi-bm-0ulp  'hidden 128 128 4 #t #t)))

(def +macos-apple-silicon-q2t-specs+
  (list
    (make-staged-kernel-spec 'q2t-gemm-bm-0ulp          'hidden 128 128 8 #t #t)
    (make-staged-kernel-spec 'q2t-fused-swiglu-bm-0ulp  'hidden 128 128 8 #t #t)))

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
    extra-specs: (append +macos-apple-silicon-ptq1-raw-specs+ +macos-apple-silicon-q2t-specs+)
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
