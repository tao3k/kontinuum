;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record List)
        (only-in :clan/poo/number Integer)
        "./objects.ss")
(export AscentSchedulerType
        SchedulerDeltaAlist
        SchedulerPlanAlist
        WaveFormationAlist
        AscentBenchmarkAlist
        AscentResultValue
        AscentSchedulerScopeType)

(define-type (AscentSchedulerType @ Type.)
  .element?: ascent-scheduler?)

(define-type (SchedulerDeltaAlist @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap pair? v))))

(define-type (SchedulerPlanAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'runnable v)
                    (assq 'offload v)
                    (assq 'prefetch v)
                    (assq 'reclaim v)
                    (assq 'route-affine v)
                    (assq 'route-spillover v)
                    #t)))

(define-type (WaveFormationAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'admissible v)
                    (assq 'dep-blocked v)
                    (assq 'sla-urgent v)
                    (assq 'lineage-members v)
                    (assq 'spec-eligible v)
                    #t)))

(define-type (AscentBenchmarkAlist @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (assq 'ticks v)
                    (assq 'us-per-tick v)
                    (assq 'affine-routes v)
                    (assq 'spillover-migrations v)
                    #t)))

(define-type (AscentResultValue @ Type.)
  .element?: (lambda (v) (not (not v))))

(define-type AscentSchedulerScopeType
  (.cc (Record create-ascent-scheduler: [(.cc Function. inputs: [] outputs: [AscentSchedulerType])]
               scheduler-update!: [(.cc Function. inputs: [AscentSchedulerType SchedulerDeltaAlist] outputs: [AscentResultValue])]
               scheduler-query-plan: [(.cc Function. inputs: [AscentSchedulerType] outputs: [SchedulerPlanAlist])]
               scheduler-query-invalidated: [(.cc Function. inputs: [AscentSchedulerType Integer] outputs: [(List Integer)])]
               scheduler-query-wave-formation: [(.cc Function. inputs: [AscentSchedulerType] outputs: [WaveFormationAlist])]
               benchmark-ascent-incremental-ticks: [(.cc Function. inputs: [] optional: [Integer Integer] outputs: [AscentBenchmarkAlist])])
       identity: 'ascent-scheduler/scope
       sealed: #t))
