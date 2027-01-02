;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu POO Root Prototype & Declarative Feature Assembly for `Server.SchedulerPlane`
;;; (`server/scheduler-plane/objects.ss`, `< 110 LOC`, pure `:clan/poo` + `Std.Contracts`).

(import (only-in :clan/poo/object .def .o object?)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.
                 QuaternaryStateManifoldMixin.
                 ThermodynamicContinuumMixin.
                 engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 def-feature-assembly
                 feature-assembly-enabled-list
                 feature-assembly-enabled?)
        (prefix-in "./features/delta-strata/objects.ss" ds.)
        (prefix-in "./features/oopp-hybrid-wave/objects.ss" ohw.)
        (prefix-in "./features/sse-zero-rollback/objects.ss" szr.)
        (prefix-in "./features/speculative-cascade/objects.ss" sc.)
        (prefix-in "./features/continuation-session/objects.ss" cs.)
        "./func.ss")

(export
  SchedulerPlaneProto.
  SchedulerPlaneWithFeatures.
  scheduler-plane-admissible?
  scheduler-plane-enabled-features
  scheduler-plane-feature-enabled?
  (import: "./func.ss"))

(declare (block) (standard-bindings) (extended-bindings))

(.def (SchedulerPlaneProto. self
        [ShannonSourceChannelContractMixin.
         QuaternaryStateManifoldMixin.
         ThermodynamicContinuumMixin.])
  feature-name:           'server-continuous-batching-scheduler-plane
  implementation-name:    'poo-vsync-wavefront-continuation-scheduler
  zero-ulp-exact?:        #t
  substrate-id:           'unified-memory-wavefront-scheduler
  full-obligation-mask:   #b1111
  obligation-dep-masks:   '(#b0001 #b0010 #b0100 #b1000)
  tau-cert-mnats-ceiling: 105)

(def-feature-assembly SchedulerPlaneWithFeatures.
  base: SchedulerPlaneProto.
  enable:
    ((delta-strata         (.o (refine := ds.EnableFeature))              #t)
     (oopp-hybrid-wave     (.o (refine := ohw.EnableFeature))             #t)
     (sse-zero-rollback    (.o (refine := szr.EnableFeature))             #t)
     (speculative-cascade  (.o (refine := sc.EnableSpeculativeCascade))   #t)
     (continuation-session (.o (refine := cs.EnableContinuationSession))  #t)))

(def (scheduler-plane-enabled-features) => :list
  (feature-assembly-enabled-list SchedulerPlaneWithFeatures.))

(def (scheduler-plane-feature-enabled? (slot-name : :symbol)) => :boolean
  (feature-assembly-enabled? SchedulerPlaneWithFeatures. slot-name))

(def (scheduler-plane-admissible?) => :boolean
  (and (engine-contract-admissible? SchedulerPlaneProto. #f)
       (scheduler-plane-feature-enabled? 'delta-strata)
       (scheduler-plane-feature-enabled? 'oopp-hybrid-wave)
       (scheduler-plane-feature-enabled? 'sse-zero-rollback)
       (scheduler-plane-feature-enabled? 'speculative-cascade)
       (scheduler-plane-feature-enabled? 'continuation-session)
       (object? SchedulerPlaneWithFeatures.)
       #t))
