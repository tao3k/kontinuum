;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export AscentScheduler
        (import: "types.ss")
        (import: "objects.ss"))

(.def AscentScheduler
  identity: 'ascent-scheduler
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.ascent-incremental
          kontinuum.cap.kv-tiering)
  core:
  (.o admissions: (.o)
      scope-contract: AscentSchedulerScopeType
      exports:
      (export-impl-slots impl.
        create-ascent-scheduler
        scheduler-update!
        scheduler-query-plan
        scheduler-query-invalidated
        scheduler-query-wave-formation
        benchmark-ascent-incremental-ticks))
  features: (.o))
