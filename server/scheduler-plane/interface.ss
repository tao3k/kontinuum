;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Server.SchedulerPlane`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export SchedulerPlane
        (import: "types.ss")
        (import: "objects.ss"))

(.def SchedulerPlane
  identity: 'scheduler-plane
  tags: '(kontinuum kontinuum.layer.server kontinuum.cap.scheduler kontinuum.cap.continuation-session)
  core: (.o admissions: (.o)
            scope-contract: SchedulerPlaneScopeType
            exports:
            (export-impl-slots impl.
              SchedulerPlaneProto.
              SchedulerPlaneWithFeatures.
              scheduler-plane-admissible?
              scheduler-plane-enabled-features
              scheduler-plane-feature-enabled?))
  features: '(delta-strata oopp-hybrid-wave sse-zero-rollback speculative-cascade continuation-session dusa-open-race))
