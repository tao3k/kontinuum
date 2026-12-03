;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NVIDIA CUDA (SM89 Ada / SM90 Hopper) Pure Overlay Kernel Profiles
;;; (`profiles/platforms/cuda-nvidia.ss`):
;;;   Pure immutable delta overlays (zero mutable registries, zero imperative loaders,
;;;   zero `:clan/poo/*`, AOT True-SMP ready).

(import :tao3k/kontinuum/profiles/inference-profiles/runtime-core
        :tao3k/kontinuum/profiles/inference-profiles/kernel-profile)

(export +cuda-nvidia-staged-specs+
        +kernel-profile-cuda-sm89+
        +kernel-profile-cuda-sm90+)

(def +cuda-nvidia-staged-specs+
  (list
    (make-staged-kernel-spec 'rmsnorm-f32               'hidden 4   4   8 #f #t)
    (make-staged-kernel-spec 'residual-rmsnorm-f32      'hidden 4   4   8 #f #t)
    (make-staged-kernel-spec 'head-rmsnorm-f32          'head   32  32  8 #f #t)
    (make-staged-kernel-spec 'ptq1-gemm-bm-0ulp         'hidden 128 128 8 #f #t)
    (make-staged-kernel-spec 'ptq1-fused-swiglu-bm-0ulp 'hidden 128 128 8 #f #t)
    (make-staged-kernel-spec 'ptq1-fused-multi-bm-0ulp  'hidden 128 128 8 #f #t)
    (make-staged-kernel-spec 'q2t-gemm-bm-0ulp          'hidden 128 128 8 #f #t)
    (make-staged-kernel-spec 'q2t-fused-swiglu-bm-0ulp  'hidden 128 128 8 #f #t)))

(def +kernel-profile-cuda-sm89+
  (make-kernel-profile-desc
    'cuda-sm89 'cuda 'cuda-sm89 -1 'any
    +cuda-sm89-q2t-rules+ +cuda-nvidia-staged-specs+ #f 49152))

(def +kernel-profile-cuda-sm90+
  (overlay-kernel-profile
    +kernel-profile-cuda-sm89+ 'cuda-sm90
    silicon-target: 'cuda-sm90
    replace-rules: +cuda-sm90-h100-rules+))
