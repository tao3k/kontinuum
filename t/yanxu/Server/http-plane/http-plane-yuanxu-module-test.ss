;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        (only-in :clan/poo/object .@ object?)
        (only-in :clan/poo/type element?)
        (prefix-in :tao3k/kontinuum/models/mtl-graph/interface mg.)
        (prefix-in :tao3k/kontinuum/server/http-plane/interface hp.)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/mcone-serving/interface mcone-srv.))
(export http-plane-yuanxu-module-test)

(def http-plane-yuanxu-module-test
  (test-suite "Server.HttpPlane Yuanxu POO Contract, Feature Refinement & prefix-in Discipline"
    (test-case "HttpPlaneProto. inherits Shannon + EpistemicEnvelope and refines all 8 features including +mcone-serving & +l0-morphism-gateway"
      (check (mg.mtl-graph-engine-admissible?) => #t)
      (check (hp.http-plane-admissible?) => #t)
      (check (element? hp.HttpPlaneScopeType (.@ (.@ hp.HttpPlane core) exports)) => #t)
      (check (hp.http-plane-enabled-features)
             => '(decision-stream escalation-stream causal-operator mcone-serving
                  microkernel-gateway cluster-gateway delimited-gateway l0-morphism-gateway))
      (check (object? (.@ hp.HttpPlaneWithFeatures. mcone-serving)) => #t)
      (check (object? (.@ hp.HttpPlaneWithFeatures. l0-morphism-gateway)) => #t)
      (check (object? (.@ hp.HttpPlaneWithFeatures. cluster-gateway)) => #t)
      (check (object? (.@ hp.HttpPlaneWithFeatures. delimited-gateway)) => #t)
      (check (object? (.@ hp.HttpPlaneWithFeatures. microkernel-gateway)) => #t)
      (check (object? (.@ (.@ hp.HttpPlaneWithFeatures. mcone-serving) policy)) => #t)
      (check (procedure? mcone-srv.execute-http-whitebox-thinking-request!) => #t))))
