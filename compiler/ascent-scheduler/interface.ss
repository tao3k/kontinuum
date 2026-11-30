;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export AscentScheduler)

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
      (.o create-ascent-scheduler: impl.create-ascent-scheduler
          scheduler-update!: impl.scheduler-update!
          scheduler-query-plan: impl.scheduler-query-plan
          scheduler-query-invalidated: impl.scheduler-query-invalidated
          scheduler-query-wave-formation: impl.scheduler-query-wave-formation
          benchmark-ascent-incremental-ticks: impl.benchmark-ascent-incremental-ticks))
  features: (.o))
