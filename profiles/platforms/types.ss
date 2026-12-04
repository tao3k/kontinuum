;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Gerbil-POO Scope Contract for `Profiles.platforms` (ZERO `Any` types).
;;; Binds every platform-specific `KernelProfile.` delta extension directly to
;;; `KernelProfileConfigType` (`KernelProfileContract`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        "../inference-profiles/types.ss")

(export PlatformKernelProfilesScopeType)

(define-type PlatformKernelProfilesScopeType
  (.cc (Record MacOSAppleSiliconHardwareProfile.: [HardwareProfileConfigType]
               MacOSAppleSiliconM4MaxHardwareProfile.: [HardwareProfileConfigType]
               CudaSm89HardwareProfile.: [HardwareProfileConfigType]
               CudaSm90HardwareProfile.: [HardwareProfileConfigType]
               MacOSAppleSiliconKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconGqaKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconHybridSsmKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconPtq1RawKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconQ2tKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconSsmGqaKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconPtq1AmxKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconPtq1RooflineKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconPtq1FastKernelProfile.: [KernelProfileConfigType]
               CudaSm89KernelProfile.: [KernelProfileConfigType]
               CudaSm90KernelProfile.: [KernelProfileConfigType])
       identity: 'profiles-platforms/scope
       sealed: #t))
