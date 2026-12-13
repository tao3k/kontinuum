;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +kernel-staging)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./staging.ss")

(export make-kernel-staging-iface
        ResidencyKernelStagingExports
        EnableResidencyKernelStaging)

(defstruct kernel-staging-adapter () final: #t)
(defmethod {reset-state! kernel-staging-adapter} (lambda (_self) (reset-staged-kernels-state!)))
(defmethod {select-platform-profile kernel-staging-adapter} (lambda (_self b sk) (select-platform-kernel-profile b sk)))
(defmethod {health-payload kernel-staging-adapter} (lambda (_self) (staged-kernels-health-payload)))

(def (make-kernel-staging-iface)
  (KernelStagingIface (make-kernel-staging-adapter)))

(def ResidencyKernelStagingExports
  (.o (feature := 'residency-kernel-staging)
      (implementation := 'wave-compiler-cas-msl-kernel-staging-and-promotion)
      (library := 'tao3k/kontinuum/runtime/residency/features/kernel-staging/interface)
      (kernel-staging-iface := (make-kernel-staging-iface))
      (stage-server-kernels! := stage-server-kernels!)
      (staged-kernels-health-payload := staged-kernels-health-payload)))

(def (EnableResidencyKernelStaging (inherited :~ object?))
  (.o (:: self inherited)
      (kernel-staging := ResidencyKernelStagingExports)))
