;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +kernel-staging)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out KernelStagingIface)
  ResidencyKernelStagingFeatureContract)

(interface KernelStagingIface
  (reset-state!)
  (select-platform-profile backend state-kind)
  (health-payload))

(def ResidencyKernelStagingFeatureContract
  (make-feature-scope-contract
    'residency/kernel-staging-feature
    'kernel-staging
    'residency-kernel-staging
    'wave-compiler-cas-msl-kernel-staging-and-promotion))
