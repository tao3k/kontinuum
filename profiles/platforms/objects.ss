;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Platform KernelProfile Extensions (`profiles/platforms/objects.ss`):
;;;   Mirrors `models/qwen35/objects.ss` (`@ [KernelProfile.]` delta inheritance)
;;;   for macOS Apple Silicon (M2 Pro / M3 / M4) and NVIDIA CUDA (SM89 / SM90).
;;;   Callers mix/extend these objects via `.def` / `.mix` and lower directly into
;;;   zero-POO AOT `kernel-profile-desc` via `lower-kernel-profile`.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/profiles/inference-profiles/runtime-core
        :tao3k/kontinuum/profiles/inference-profiles/configs
        "./macos-apple-silicon.ss"
        "./cuda-nvidia.ss")

(export MacOSAppleSiliconKernelProfile.
        MacOSAppleSiliconGqaKernelProfile.
        MacOSAppleSiliconHybridSsmKernelProfile.
        MacOSAppleSiliconPtq1RawKernelProfile.
        MacOSAppleSiliconQ2tKernelProfile.
        CudaSm89KernelProfile.
        CudaSm90KernelProfile.)

(.def (MacOSAppleSiliconKernelProfile. @ [KernelProfile.])
  profile-id: 'apple8-base
  backend: 'apple-metal
  silicon-target: 'apple8-m2pro
  state-kind: 'any
  weight-dtype: 'any
  dispatch-rules: +apple8-m2pro-q2t-rules+
  staged-specs: +macos-apple-silicon-base-specs+
  require-audit-0ulp?: #f
  max-sram-bytes: 32768)

(.def (MacOSAppleSiliconGqaKernelProfile. @ [MacOSAppleSiliconKernelProfile.])
  profile-id: 'apple8-gqa
  state-kind: 'paged-kv
  staged-specs: (append +macos-apple-silicon-base-specs+
                        +macos-apple-silicon-gqa-specs+))

(.def (MacOSAppleSiliconHybridSsmKernelProfile. @ [MacOSAppleSiliconKernelProfile.])
  profile-id: 'apple8-hybrid-ssm
  state-kind: 'ssm-snapshot
  weight-dtype: 'ptq1_0
  staged-specs: (append +macos-apple-silicon-base-specs+
                        +macos-apple-silicon-ptq1-raw-specs+
                        +macos-apple-silicon-q2t-specs+))

(.def (MacOSAppleSiliconPtq1RawKernelProfile. @ [MacOSAppleSiliconKernelProfile.])
  profile-id: 'apple8-ptq1-raw
  state-kind: 'ssm-snapshot
  weight-dtype: 'ptq1_0
  staged-specs: +macos-apple-silicon-ptq1-raw-specs+
  require-audit-0ulp?: #t)

(.def (MacOSAppleSiliconQ2tKernelProfile. @ [MacOSAppleSiliconKernelProfile.])
  profile-id: 'apple8-q2t
  state-kind: 'ssm-snapshot
  weight-dtype: 'q2t
  staged-specs: +macos-apple-silicon-q2t-specs+
  require-audit-0ulp?: #t)

(.def (CudaSm89KernelProfile. @ [KernelProfile.])
  profile-id: 'cuda-sm89
  backend: 'cuda
  silicon-target: 'cuda-sm89
  state-kind: 'any
  weight-dtype: 'any
  dispatch-rules: +cuda-sm89-q2t-rules+
  staged-specs: +cuda-nvidia-staged-specs+
  require-audit-0ulp?: #f
  max-sram-bytes: 49152)

(.def (CudaSm90KernelProfile. @ [CudaSm89KernelProfile.])
  profile-id: 'cuda-sm90
  silicon-target: 'cuda-sm90
  dispatch-rules: +cuda-sm90-h100-rules+)
