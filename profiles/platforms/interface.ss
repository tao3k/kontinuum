;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Module Interface for `Profiles.platforms` (Platform-Specific KernelProfile
;;; POO delta objects for macOS Apple Silicon & NVIDIA CUDA).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export PlatformKernelProfiles)

(.def PlatformKernelProfiles
  identity: 'platforms
  tags: '(kontinuum kontinuum.layer.profile kontinuum.profile.platforms)
  core:
  (.o admissions: (.o)
      scope-contract: PlatformKernelProfilesScopeType
      exports:
      (export-impl-slots impl.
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
        MacOSAppleSiliconPtq1RooflineKernelProfile.
        MacOSAppleSiliconPtq1FastKernelProfile.
        CudaSm89KernelProfile.
        CudaSm90KernelProfile.
        UniversalMachine.
        AppleSiliconProMachine.
        CudaTensorMachine.))
  features: (.o))
