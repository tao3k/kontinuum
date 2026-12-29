;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu POO Root Prototype & Declarative Feature Assembly for `Server.HttpPlane`
;;; (`server/http-plane/objects.ss`, `< 120 LOC`, pure `:clan/poo` + `Std.Contracts`).

(import (only-in :clan/poo/object .def .o object?)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.
                 EpistemicEnvelopeContractMixin.
                 engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 def-feature-assembly
                 feature-assembly-enabled-list
                 feature-assembly-enabled?)
        (prefix-in "./features/decision-stream/objects.ss" ds.)
        (prefix-in "./features/escalation-stream/objects.ss" es.)
        (prefix-in "./features/causal-operator/objects.ss" co.)
        (prefix-in "./features/mcone-serving/objects.ss" ms.)
        (prefix-in "./features/microkernel-gateway/objects.ss" mgw.)
        (prefix-in "./features/cluster-gateway/objects.ss" cgw.)
        (prefix-in "./features/delimited-gateway/objects.ss" dgw.)
        (prefix-in "./features/l0-morphism-gateway/objects.ss" l0gw.)
        "./func.ss")

(export
  HttpPlaneProto.
  HttpPlaneWithFeatures.
  http-plane-admissible?
  http-plane-enabled-features
  http-plane-feature-enabled?
  http-plane-sync-convergence-requirements
  (import: "./func.ss"))

(declare (block) (standard-bindings) (extended-bindings))

(def http-plane-sync-convergence-requirements
  '(REQ-HPSC-1 REQ-HPSC-2 REQ-HPSC-3 REQ-HPSC-4 REQ-HPSC-5 REQ-HPSC-6))

(.def (HttpPlaneProto. self
        [ShannonSourceChannelContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:        'server-openai-http-sse-serving-plane
  implementation-name: 'poo-yuanxu-unified-http-plane
  zero-ulp-exact?:     #t
  substrate-id:        'http-sse-and-staging-serving-gateway
  sync-requirements:   http-plane-sync-convergence-requirements)

(def-feature-assembly HttpPlaneWithFeatures.
  base: HttpPlaneProto.
  enable:
    ((decision-stream     (.o (refine := ds.EnableDecisionStream))       #t)
     (escalation-stream   (.o (refine := es.EnableEscalationStream))     #t)
     (causal-operator     (.o (refine := co.EnableCausalOperator))       #t)
     (mcone-serving       (.o (refine := ms.EnableMconeServing))         #t)
     (microkernel-gateway (.o (refine := mgw.EnableMicrokernelGateway))  #t)
     (cluster-gateway     (.o (refine := cgw.EnableClusterGateway))      #t)
     (delimited-gateway   (.o (refine := dgw.EnableDelimitedGateway))    #t)
     (l0-morphism-gateway (.o (refine := l0gw.EnableL0MorphismGateway))  #t)))

(def (http-plane-enabled-features) => :list
  (feature-assembly-enabled-list HttpPlaneWithFeatures.))

(def (http-plane-feature-enabled? (slot-name : :symbol)) => :boolean
  (feature-assembly-enabled? HttpPlaneWithFeatures. slot-name))

(def (http-plane-admissible?) => :boolean
  (and (engine-contract-admissible? HttpPlaneProto. #f)
       (http-plane-feature-enabled? 'decision-stream)
       (http-plane-feature-enabled? 'escalation-stream)
       (http-plane-feature-enabled? 'causal-operator)
       (http-plane-feature-enabled? 'mcone-serving)
       (http-plane-feature-enabled? 'microkernel-gateway)
       (http-plane-feature-enabled? 'cluster-gateway)
       (http-plane-feature-enabled? 'delimited-gateway)
       (http-plane-feature-enabled? 'l0-morphism-gateway)
       (object? HttpPlaneWithFeatures.)
       #t))
