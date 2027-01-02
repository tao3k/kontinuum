;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Platform KernelProfile Extensions (`profiles/platforms/objects.ss`):
;;;   Mirrors `models/qwen35/objects.ss` (`@ [KernelProfile.]` delta inheritance)
;;;   for macOS Apple Silicon (M2 Pro / M3 / M4) and NVIDIA CUDA (SM89 / SM90).
;;;   Callers mix/extend these objects via `.def` / `.mix` and lower directly into
;;;   POO-lowered AOT `kernel-profile-desc` via `lower-kernel-profile`.

(import (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/profiles/inference/configs
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/kernels
        "./macos-apple-silicon.ss"
        "./cuda-nvidia.ss"
        "./types.ss"
        "./funcs.ss"
        "./universal.ss"
        "./apple-silicon-pro.ss"
        "./cuda-tensor.ss"
        "./ascend-cube.ss")

(export (import: "./types.ss")
        (import: "./funcs.ss")
        (import: "./universal.ss")
        (import: "./apple-silicon-pro.ss")
        (import: "./cuda-tensor.ss")
        (import: "./ascend-cube.ss")
        MacOSAppleSiliconHardwareProfile.
        MacOSAppleSiliconM4MaxHardwareProfile.
        CudaSm89HardwareProfile.
        CudaSm90HardwareProfile.
        MacOSAppleSiliconKernelProfile.
        MacOSAppleSiliconGqaKernelProfile.
        MacOSAppleSiliconHybridSsmKernelProfile.
        MacOSAppleSiliconPtq1RawKernelProfile.
        MacOSAppleSiliconQ2tKernelProfile.
        MacOSAppleSiliconSsmGqaKernelProfile.
        MacOSAppleSiliconPtq1AmxKernelProfile.
        MacOSAppleSiliconPtq1FastKernelProfile.
        CudaSm89KernelProfile.
        CudaSm90KernelProfile.)

(.def (MacOSAppleSiliconHardwareProfile. @ [HardwareConfig.])
  profile-id: 'apple8-m2pro-32gb
  backend: 'apple-metal
  silicon-target: 'apple8-m2pro
  max-sram-bytes: 32768
  ram-mib: 32768
  ssm-pool-mib: 4096
  ssm-ring-max-mib: 512
  tier3-disk-mib: 8192
  host-workers: 8)

(.def (MacOSAppleSiliconM4MaxHardwareProfile. @ [MacOSAppleSiliconHardwareProfile.])
  profile-id: 'apple9-m4max-128gb
  silicon-target: 'apple9-m3m4
  ram-mib: 131072
  ssm-pool-mib: 16384
  ssm-ring-max-mib: 2048
  tier3-disk-mib: 32768
  host-workers: 12)

(.def (CudaSm89HardwareProfile. @ [HardwareConfig.])
  profile-id: 'cuda-sm89-rtx4090-24gb
  backend: 'cuda
  silicon-target: 'cuda-sm89
  max-sram-bytes: 49152
  ram-mib: 24576
  ssm-pool-mib: 3072
  ssm-ring-max-mib: 512
  tier3-disk-mib: 16384
  host-workers: 8)

(.def (CudaSm90HardwareProfile. @ [CudaSm89HardwareProfile.])
  profile-id: 'cuda-sm90-h100-80gb
  silicon-target: 'cuda-sm90
  ram-mib: 81920
  ssm-pool-mib: 16384
  ssm-ring-max-mib: 2048
  tier3-disk-mib: 65536
  host-workers: 16)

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
  staged-specs: => (lambda (base) (append base +macos-apple-silicon-gqa-specs+)))

(.def (MacOSAppleSiliconHybridSsmKernelProfile. @ [MacOSAppleSiliconKernelProfile.])
  profile-id: 'apple8-hybrid-ssm
  state-kind: 'ssm-snapshot
  weight-dtype: 'ptq1_0
  staged-specs: => (lambda (base)
                     (append base
                             +macos-apple-silicon-ptq1-raw-specs+
                             +macos-apple-silicon-q2t-specs+
                             (map lower-gpu-kernel->spec +all-gpu-kernels+))))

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

(.def (MacOSAppleSiliconSsmGqaKernelProfile. @ [MacOSAppleSiliconKernelProfile.])
  profile-id: 'apple8-ssm-gqa
  state-kind: 'ssm-snapshot
  weight-dtype: 'any
  staged-specs: (map lower-gpu-kernel->spec +ssm-gqa-kernels+)
  require-audit-0ulp?: #t)

(.def (MacOSAppleSiliconPtq1AmxKernelProfile. @ [MacOSAppleSiliconKernelProfile.])
  profile-id: 'apple8-ptq1-amx
  state-kind: 'ssm-snapshot
  weight-dtype: 'ptq1_0
  staged-specs: (map lower-gpu-kernel->spec +ptq1-amx-kernels+)
  require-audit-0ulp?: #f)

(.def (MacOSAppleSiliconPtq1FastKernelProfile. @ [MacOSAppleSiliconKernelProfile.])
  profile-id: 'apple8-ptq1-x3-fast
  state-kind: 'ssm-snapshot
  weight-dtype: 'ptq1_0
  staged-specs: (map lower-gpu-kernel->spec +ptq1-x3-fast-kernels+)
  require-audit-0ulp?: #f)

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

(for-each force-object
          (list MacOSAppleSiliconHardwareProfile.
                MacOSAppleSiliconM4MaxHardwareProfile.
                CudaSm89HardwareProfile.
                CudaSm90HardwareProfile.
                MacOSAppleSiliconKernelProfile.
                MacOSAppleSiliconGqaKernelProfile.
                MacOSAppleSiliconHybridSsmKernelProfile.
                MacOSAppleSiliconPtq1RawKernelProfile.
                MacOSAppleSiliconQ2tKernelProfile.
                MacOSAppleSiliconSsmGqaKernelProfile.
                MacOSAppleSiliconPtq1AmxKernelProfile.
                MacOSAppleSiliconPtq1FastKernelProfile.
                CudaSm89KernelProfile.
                CudaSm90KernelProfile.))

(register-machine-profile! AppleSiliconProMachine.)
(register-machine-profile! CudaTensorMachine.)
(register-machine-profile! AscendCubeMachine.)
