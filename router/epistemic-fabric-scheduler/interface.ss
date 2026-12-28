;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Router.epistemic-fabric-scheduler`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export EpistemicFabricScheduler)

(.def EpistemicFabricScheduler
  identity: 'epistemic-fabric-scheduler
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.tri-fabric-tb5-rocev2-hixl-scheduler
          kontinuum.cap.two-sort-2m-byzantine-tie-quarantine
          kontinuum.cap.vocab-centroid-epilogue-coupled-dispatch)
  core:
  (.o admissions: (.o)
      scope-contract: RouterEpistemicFabricSchedulerScopeType
      exports:
      (export-impl-slots impl.
        RouterEpistemicFabricSchedulerProto.
        router-epistemic-fabric-scheduler-metrics
        reset-router-epistemic-fabric-scheduler-metrics!
        make-fabric-peer-transfer
        router-schedule-tri-fabric-with-vocab-epilogue!
        router-recertify-epistemic-fabric-policy!))
  features: (.o))
