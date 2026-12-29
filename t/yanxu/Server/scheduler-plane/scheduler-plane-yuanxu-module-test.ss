;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (only-in :clan/poo/type element?)
        (prefix-in :tao3k/kontinuum/server/scheduler-plane/interface sp.))
(export scheduler-plane-yuanxu-module-test)

(def scheduler-plane-yuanxu-module-test
  (test-suite "Server.SchedulerPlane Yuanxu POO Contract & Feature Refinement"
    (test-case "SchedulerPlaneProto. inherits Shannon + QuaternaryManifold + ThermodynamicContinuum and refines all 5 features"
      (check (sp.scheduler-plane-admissible?) => #t)
      (check (element? sp.SchedulerPlaneScopeType (.@ (.@ sp.SchedulerPlane core) exports)) => #t)
      (check (sp.scheduler-plane-enabled-features)
             => '(delta-strata oopp-hybrid-wave sse-zero-rollback speculative-cascade continuation-session))
      (check (object? (.@ sp.SchedulerPlaneWithFeatures. speculative-cascade)) => #t)
      (check (object? (.@ sp.SchedulerPlaneWithFeatures. continuation-session)) => #t)
      (check (sp.scheduler-clamp-batch-quantum 12 8) => 8))))
