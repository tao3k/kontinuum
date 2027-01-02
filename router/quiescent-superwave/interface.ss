;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Router.quiescent-superwave`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export QuiescentSuperwave)

(.def QuiescentSuperwave
  identity: 'quiescent-superwave
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.vsync-persistent-superwave-coscheduling
          kontinuum.cap.quiescent-pareto-stile-champion-hotbind)
  core:
  (.o admissions: (.o)
      scope-contract: RouterQuiescentSuperwaveScopeType
      exports:
      (export-impl-slots impl.
        RouterQuiescentSuperwaveProto.
        router-quiescent-superwave-metrics
        reset-router-quiescent-superwave-metrics!
        create-router-quiescent-superwave-coordinator
        router-begin-vsync-persistent-superwave-turn!
        router-end-quiescent-superwave-turn!
        router-propose-pareto-champion-hotbind!
        router-record-superwave-silicon-telemetry!))
  features: (.o))
