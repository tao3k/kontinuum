;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Type. Function. Record List)
        (only-in :clan/poo/number Integer)
        "./objects.ss")
(export +ascent-edb-arity-table+
        ascent-edb-relation-arity
        scheduler-delta-alist-valid?
        scheduler-plan-alist-valid?
        wave-formation-alist-valid?
        ascent-benchmark-alist-valid?
        AscentSchedulerType
        SchedulerDeltaAlist
        SchedulerPlanAlist
        WaveFormationAlist
        AscentBenchmarkAlist
        AscentResultValue
        AscentSchedulerScopeType)

;; Load-time immutable O(1) eq? LUT mapping every valid Ascent scheduler EDB
;; relation symbol to its exact tuple arity (1 or 2). Zero runtime mutation.
(def +ascent-edb-arity-table+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'hbm_pressure 1)
    (hash-put! ht 'fact_invalidated 1)
    (hash-put! ht 'cont_status 2)
    (hash-put! ht 'cont_eta 2)
    (hash-put! ht 'cont_kv 2)
    (hash-put! ht 'cont_prefix 2)
    (hash-put! ht 'block_tier 2)
    (hash-put! ht 'node_prefix 2)
    (hash-put! ht 'node_load 2)
    (hash-put! ht 'node_cap 2)
    (hash-put! ht 'branch_fact_dep 2)
    (hash-put! ht 'cont_waits_on 2)
    (hash-put! ht 'cont_sla_slack 2)
    (hash-put! ht 'cont_overlap 2)
    (hash-put! ht 'cont_lineage 2)
    ht))

(def (ascent-edb-relation-arity rel) => :fixnum
  (if (symbol? rel)
    (let ((a (hash-get +ascent-edb-arity-table+ rel)))
      (if (fixnum? a) (:- a :fixnum) 0))
    0))

(def (%fixnum-tuple-of-arity? row (arity : :fixnum)) => :boolean
  (if (let lp ((xs row) (n 0))
        (cond
         ((null? xs) (fx= n arity))
         ((pair? xs)
          (and (fixnum? (car xs))
               (fx< n arity)
               (lp (cdr xs) (fx+ n 1))))
         (else #f)))
    #t #f))

(def (%fixnum-tuple-list-of-arity? rows (arity : :fixnum)) => :boolean
  (if (let lp ((xs rows))
        (cond
         ((null? xs) #t)
         ((pair? xs)
          (and (%fixnum-tuple-of-arity? (car xs) arity)
               (lp (cdr xs))))
         (else #f)))
    #t #f))

(def (%scheduler-delta-row-valid? rel row (arity : :fixnum)) => :boolean
  (and (%fixnum-tuple-of-arity? row arity)
       (case rel
         ((cont_status)
          (let ((st (:- (cadr row) :fixnum)))
            (or (fx= st +status-ready+)
                (fx= st +status-suspended+)
                (fx= st +status-pruned+))))
         ((block_tier)
          (let ((tr (:- (cadr row) :fixnum)))
            (or (fx= tr +tier-hbm+)
                (fx= tr +tier-dram+)
                (fx= tr +tier-rdma+))))
         ((hbm_pressure)
          (let ((fl (:- (car row) :fixnum)))
            (or (fx= fl 0) (fx= fl 1))))
         ((cont_overlap)
          (let ((fl (:- (cadr row) :fixnum)))
            (or (fx= fl 0) (fx= fl 1))))
         ((cont_eta node_load cont_sla_slack)
          (fx>= (:- (cadr row) :fixnum) 0))
         ((node_cap)
          (fx> (:- (cadr row) :fixnum) 0))
         (else #t))))

;; Single-pass O(N) EDB delta validator using O(1) relation-arity LUT.
(def (scheduler-delta-alist-valid? v) => :boolean
  (if (let lp ((xs v))
        (cond
         ((null? xs) #t)
         ((pair? xs)
          (let ((e (car xs)))
            (and (pair? e)
                 (let* ((rel (car e))
                        (arity (ascent-edb-relation-arity rel)))
                   (and (fx> arity 0)
                        (let rlp ((rs (cdr e)))
                          (cond
                           ((null? rs) #t)
                           ((pair? rs)
                            (and (%scheduler-delta-row-valid? rel (car rs) arity)
                                 (rlp (cdr rs))))
                           (else #f)))))
                 (lp (cdr xs)))))
         (else #f)))
    #t #f))

;; Single-pass zero-alloc bitmask O(N) plan validator (replaces 6x assq scans).
;; Bits: 1=runnable(1), 2=offload(2), 4=prefetch(2), 8=reclaim(2),
;;       16=route-affine(2), 32=route-spillover(3).
(def (scheduler-plan-alist-valid? v) => :boolean
  (if (let lp ((xs v) (mask 0))
        (cond
         ((null? xs) (fx= mask #x3f))
         ((pair? xs)
          (let ((e (car xs)))
            (if (not (pair? e))
              #f
              (let ((k (car e)) (rows (cdr e)))
                (case k
                  ((runnable)
                   (and (%fixnum-tuple-list-of-arity? rows 1)
                        (lp (cdr xs) (fxior mask 1))))
                  ((offload)
                   (and (%fixnum-tuple-list-of-arity? rows 2)
                        (lp (cdr xs) (fxior mask 2))))
                  ((prefetch)
                   (and (%fixnum-tuple-list-of-arity? rows 2)
                        (lp (cdr xs) (fxior mask 4))))
                  ((reclaim)
                   (and (%fixnum-tuple-list-of-arity? rows 2)
                        (lp (cdr xs) (fxior mask 8))))
                  ((route-affine)
                   (and (%fixnum-tuple-list-of-arity? rows 2)
                        (lp (cdr xs) (fxior mask 16))))
                  ((route-spillover)
                   (and (%fixnum-tuple-list-of-arity? rows 3)
                        (lp (cdr xs) (fxior mask 32))))
                  ((invalidate-branch)
                   (and (%fixnum-tuple-list-of-arity? rows 2)
                        (lp (cdr xs) mask)))
                  (else
                   (and (symbol? k) (lp (cdr xs) mask))))))))
         (else #f)))
    #t #f))

;; Single-pass zero-alloc bitmask O(N) wave-formation validator (replaces 5x assq scans).
;; Bits: 1=admissible(1), 2=dep-blocked(1), 4=sla-urgent(1),
;;       8=lineage-members(2), 16=spec-eligible(1).
(def (wave-formation-alist-valid? v) => :boolean
  (if (let lp ((xs v) (mask 0))
        (cond
         ((null? xs) (fx= mask #x1f))
         ((pair? xs)
          (let ((e (car xs)))
            (if (not (pair? e))
              #f
              (let ((k (car e)) (rows (cdr e)))
                (case k
                  ((admissible)
                   (and (%fixnum-tuple-list-of-arity? rows 1)
                        (lp (cdr xs) (fxior mask 1))))
                  ((dep-blocked)
                   (and (%fixnum-tuple-list-of-arity? rows 1)
                        (lp (cdr xs) (fxior mask 2))))
                  ((sla-urgent)
                   (and (%fixnum-tuple-list-of-arity? rows 1)
                        (lp (cdr xs) (fxior mask 4))))
                  ((lineage-members)
                   (and (%fixnum-tuple-list-of-arity? rows 2)
                        (lp (cdr xs) (fxior mask 8))))
                  ((spec-eligible)
                   (and (%fixnum-tuple-list-of-arity? rows 1)
                        (lp (cdr xs) (fxior mask 16))))
                  (else
                   (and (symbol? k) (lp (cdr xs) mask))))))))
         (else #f)))
    #t #f))

;; Single-pass zero-alloc bitmask O(N) benchmark validator (replaces 4x assq scans).
;; Bits: 1=ticks(>0), 2=us-per-tick(finite>=0), 4=affine-routes(>=0), 8=spillover-migrations(>=0).
(def (ascent-benchmark-alist-valid? v) => :boolean
  (if (let lp ((xs v) (mask 0))
        (cond
         ((null? xs) (fx= mask #x0f))
         ((pair? xs)
          (let ((e (car xs)))
            (if (not (pair? e))
              #f
              (let ((k (car e)) (val (cdr e)))
                (case k
                  ((ticks)
                   (and (fixnum? val) (fx> val 0)
                        (lp (cdr xs) (fxior mask 1))))
                  ((us-per-tick)
                   (and (real? val) (finite? val) (>= val 0)
                        (lp (cdr xs) (fxior mask 2))))
                  ((affine-routes)
                   (and (fixnum? val) (fx>= val 0)
                        (lp (cdr xs) (fxior mask 4))))
                  ((spillover-migrations)
                   (and (fixnum? val) (fx>= val 0)
                        (lp (cdr xs) (fxior mask 8))))
                  (else
                   (and (symbol? k) (lp (cdr xs) mask))))))))
         (else #f)))
    #t #f))

(define-type (AscentSchedulerType @ Type.)
  .element?: ascent-scheduler?)

(define-type (SchedulerDeltaAlist @ Type.)
  .element?: scheduler-delta-alist-valid?)

(define-type (SchedulerPlanAlist @ Type.)
  .element?: scheduler-plan-alist-valid?)

(define-type (WaveFormationAlist @ Type.)
  .element?: wave-formation-alist-valid?)

(define-type (AscentBenchmarkAlist @ Type.)
  .element?: ascent-benchmark-alist-valid?)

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

(for-each force-object
  (list AscentSchedulerType
        SchedulerDeltaAlist
        SchedulerPlanAlist
        WaveFormationAlist
        AscentBenchmarkAlist
        AscentResultValue
        AscentSchedulerScopeType))
