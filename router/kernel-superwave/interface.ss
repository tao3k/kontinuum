;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Router.kernel-superwave`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export KernelSuperwave)

(.def KernelSuperwave
  identity: 'kernel-superwave
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.router-kernel-superwave-coscheduler
          kontinuum.cap.subturn-think-spectral-drift-handoff)
  core:
  (.o admissions: (.o)
      scope-contract: RouterKernelSuperwaveScopeType
      exports:
      (export-impl-slots impl.
        RouterKernelSuperwaveProto.
        router-kernel-superwave-metrics
        reset-router-kernel-superwave-metrics!
        router-backend->shannon-and-stile-lowering
        router-certify-stile-router-0ulp?
        router-co-schedule-kernel-superwave!
        router-evaluate-subturn-think-drift-and-handoff!
        router-recertify-kernel-superwave-policy!))
  features: (.o))
