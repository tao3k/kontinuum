;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; macOS Apple Silicon (M2 Pro / M3 / M4 Metal) Pure Overlay Kernel Profiles
;;; (`profiles/platforms/macos-apple-silicon.ss`):
;;;   Pure immutable delta overlays built over `+kernel-profile-portable-cpu+`
;;;   via `overlay-kernel-profile` (zero mutable registries, zero imperative loaders,
;;;   zero `:clan/poo/*`, AOT True-SMP ready).

(import :tao3k/kontinuum/profiles/inference-profiles/runtime-core
        :tao3k/kontinuum/profiles/inference-profiles/kernel-profile)

(export +macos-apple-silicon-base-specs+
        +macos-apple-silicon-gqa-specs+
        +macos-apple-silicon-ptq1-raw-specs+
        +macos-apple-silicon-q2t-specs+
        +kernel-profile-apple8-base+
        +kernel-profile-apple8-gqa+
        +kernel-profile-apple8-hybrid-ssm+
        +kernel-profile-apple8-ptq1-raw+
        +kernel-profile-apple8-q2t+)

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
    (make-staged-kernel-spec 'ptq1-gemm-bm-0ulp         'hidden 128 128 8 #t #t)
    (make-staged-kernel-spec 'ptq1-fused-swiglu-bm-0ulp 'hidden 128 128 8 #t #t)
    (make-staged-kernel-spec 'ptq1-fused-multi-bm-0ulp  'hidden 128 128 8 #t #t)))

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
