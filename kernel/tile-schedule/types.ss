;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Type Type. Function. Object Record List Symbol Bool)
        (only-in :clan/poo/number Integer)
        "./objects.ss")
(export barrier-edge-valid?
        barrier-edge-list-valid?
        wave-assignment-list-valid?
        tile-schedule-wave-task-index
        tile-schedule-barriers-acyclic?
        region-footprint-row-valid?
        demand-window-valid?
        sched-cursor-valid?
        sched-cut-valid?
        sched-op-valid?
        sched-program-valid?
        legality-report-valid?
        joint-cost-profile-valid?
        joint-schedule-decision-valid?
        metal-exec-plan-valid?
        TileTaskList
        BarrierEdgeList
        WaveAssignmentList
        TileSchedulePlanType
        TileScheduleContractsType
        SchedProgramType
        SchedCursorType
        SchedCursorOrFalseType
        SchedOpOrFalseType
        SchedCutType
        RegionFootprintRowType
        DemandWindowType
        LegalityReportType
        JointCostProfileType
        JointScheduleDecisionType
        MetalExecPlanType
        TileScheduleScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(def (%mk-sym-set syms)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) syms)
    ht))

;; O(1) eq? symbol sets for closed-domain schedule metadata validation.
(def +region-perm-set+     (%mk-sym-set '(read write reduce)))
(def +cut-policy-set+      (%mk-sym-set '(keep replay)))
(def +dispatch-width-set+  (%mk-sym-set '(serial paired)))
(def +effect-kind-set+     (%mk-sym-set '(pure-cow-multishot linear-one-shot committed-external)))

(def (%non-empty-sym? x) => :boolean
  (if (and (symbol? x) (fx> (string-length (symbol->string x)) 0)) #t #f))

(def (%non-neg-int? x) => :boolean
  (if (and (exact-integer? x) (>= x 0)) #t #f))

;; Directed non-self-loop positive-ID barrier edge `(src dst)`.
(def (barrier-edge-valid? edge) => :boolean
  (if (and (pair? edge)
           (pair? (cdr edge))
           (null? (cddr edge))
           (let ((src (car edge))
                 (dst (cadr edge)))
             (and (fixnum? src) (fx> src 0)
                  (fixnum? dst) (fx> dst 0)
                  (not (fx= src dst)))))
    #t
    #f))

(def (barrier-edge-list-valid? edges) => :boolean
  (if (and (list? edges)
           (let lp ((xs edges))
             (cond
               ((null? xs) #t)
               ((barrier-edge-valid? (car xs)) (lp (cdr xs)))
               (else #f))))
    #t
    #f))

;; Single-pass O(N) wave-to-task index validating non-empty waves, positive IDs, and global uniqueness.
(def (tile-schedule-wave-task-index waves)
  (unless (list? waves)
    (error "tile-schedule-wave-task-index: expected list of waves" waves))
  (let ((idx (make-hash-table-eqv)))
    (let lp-w ((ws waves) (wi 0))
      (if (null? ws)
        idx
        (let ((wave (car ws)))
          (unless (and (pair? wave) (list? wave))
            (error "tile-schedule-wave-task-index: wave must be non-empty list" wave))
          (let lp-t ((ts wave))
            (if (null? ts)
              (lp-w (cdr ws) (fx+ wi 1))
              (let ((tid (car ts)))
                (unless (and (fixnum? tid) (fx> tid 0))
                  (error "tile-schedule-wave-task-index: invalid task id" tid))
                (when (hash-key? idx tid)
                  (error "tile-schedule-wave-task-index: duplicate task id across waves" tid))
                (hash-put! idx tid wi)
                (lp-t (cdr ts))))))))))

(def (wave-assignment-list-valid? waves) => :boolean
  (if (and (list? waves)
           (let ((seen (make-hash-table-eqv)))
             (let lp-w ((ws waves))
               (if (null? ws)
                 #t
                 (let ((wave (car ws)))
                   (if (and (pair? wave) (list? wave))
                     (let lp-t ((ts wave))
                       (if (null? ts)
                         (lp-w (cdr ws))
                         (let ((tid (car ts)))
                           (if (and (fixnum? tid) (fx> tid 0) (not (hash-key? seen tid)))
                             (begin
                               (hash-put! seen tid #t)
                               (lp-t (cdr ts)))
                             #f))))
                     #f))))))
    #t
    #f))

;; O(N + E) acyclicity & ordering verifier: every barrier edge `(src dst)` satisfies `wave(src) < wave(dst)`.
(def (tile-schedule-barriers-acyclic? waves edges) => :boolean
  (if (and (wave-assignment-list-valid? waves)
           (barrier-edge-list-valid? edges))
    (let ((idx (tile-schedule-wave-task-index waves)))
      (if (let lp ((es edges))
            (if (null? es)
              #t
              (let* ((e (car es))
                     (src-w (hash-get idx (car e)))
                     (dst-w (hash-get idx (cadr e))))
                (if (and (fixnum? src-w)
                         (fixnum? dst-w)
                         (fx< (:- src-w :fixnum) (:- dst-w :fixnum)))
                  (lp (cdr es))
                  #f))))
        #t
        #f))
    #f))

;; `(region-id perm version op-id)` row emitted by `inspect-region-footprint`.
(def (region-footprint-row-valid? row) => :boolean
  (if (and (pair? row)
           (pair? (cdr row))
           (pair? (cddr row))
           (pair? (cdddr row))
           (null? (cddddr row))
           (let ((reg (car row))
                 (perm (cadr row))
                 (ver (caddr row))
                 (oid (cadddr row)))
             (and (%non-empty-sym? reg)
                  (symbol? perm) (hash-key? +region-perm-set+ perm)
                  (fixnum? ver) (fx>= ver 0)
                  (fixnum? oid) (fx> oid 0))))
    #t
    #f))

;; `#(ready-count orphan-pages orphan-wait-us disjoint?)` vector for `solve-joint-schedule`.
(def (demand-window-valid? v) => :boolean
  (if (and (vector? v)
           (fx= (vector-length v) 4)
           (let ((ready (vector-ref v 0))
                 (orphans (vector-ref v 1))
                 (wait-us (vector-ref v 2))
                 (disj? (vector-ref v 3)))
             (and (fixnum? ready) (fx>= ready 0)
                  (%non-neg-int? orphans)
                  (%non-neg-int? wait-us)
                  (boolean? disj?))))
    #t
    #f))

(def (sched-cursor-valid? c) => :boolean
  (if (and (sched-cursor? c)
           (fixnum? (sched-cursor-op-id c))
           (fx> (sched-cursor-op-id c) 0)
           (%non-empty-sym? (sched-cursor-op-name c))
           (%non-empty-sym? (sched-cursor-region-id c)))
    #t
    #f))

(def (sched-cut-valid? c) => :boolean
  (if (and (sched-cut? c)
           (%non-empty-sym? (sched-cut-cut-id c))
           (fixnum? (sched-cut-after-op-id c))
           (fx> (sched-cut-after-op-id c) 0)
           (symbol? (sched-cut-policy c))
           (hash-key? +cut-policy-set+ (sched-cut-policy c))
           (list? (sched-cut-saved-regions c)))
    #t
    #f))

(def (sched-op-valid? op) => :boolean
  (if (and (sched-op? op)
           (fixnum? (sched-op-id op)) (fx> (sched-op-id op) 0)
           (%non-empty-sym? (sched-op-name op))
           (%non-empty-sym? (sched-op-op-kind op))
           (%non-empty-sym? (sched-op-region-id op))
           (fixnum? (sched-op-tile-m op)) (fx> (sched-op-tile-m op) 0)
           (fixnum? (sched-op-tile-n op)) (fx> (sched-op-tile-n op) 0)
           (symbol? (sched-op-effect-kind op))
           (hash-key? +effect-kind-set+ (sched-op-effect-kind op))
           (boolean? (sched-op-batch-invariant? op))
           (list? (sched-op-accesses op))
           (list? (sched-op-after-ids op))
           (fixnum? (sched-op-cost-us op)) (fx>= (sched-op-cost-us op) 0)
           (%non-empty-sym? (sched-op-replay-scope-cut op)))
    #t
    #f))

(def (sched-program-valid? p) => :boolean
  (if (and (sched-program? p)
           (%non-empty-sym? (sched-program-name p))
           (list? (sched-program-ops p))
           (andmap sched-op-valid? (sched-program-ops p))
           (list? (sched-program-cuts p))
           (andmap sched-cut-valid? (sched-program-cuts p))
           (fixnum? (sched-program-pack-group-width p))
           (fx> (sched-program-pack-group-width p) 0)
           (symbol? (sched-program-dispatch-width p))
           (hash-key? +dispatch-width-set+ (sched-program-dispatch-width p))
           (boolean? (sched-program-require-0ulp? p))
           (fixnum? (sched-program-budget-pages p))
           (fx> (sched-program-budget-pages p) 0)
           (fixnum? (sched-program-peak-pages p))
           (fx>= (sched-program-peak-pages p) 0)
           (list? (sched-program-history p)))
    #t
    #f))

;; Enforces strict conservation: `legal? <-> (acyclic? && budget-ok? && no hazards/illegal-replays/non-det)`.
(def (legality-report-valid? r) => :boolean
  (if (and (legality-report? r)
           (let ((leg? (legality-report-legal? r))
                 (acy? (legality-report-acyclic? r))
                 (haz  (legality-report-hazard-pairs r))
                 (bad  (legality-report-illegal-replay-ops r))
                 (ndet (legality-report-non-det-ops r))
                 (bok? (legality-report-budget-ok? r))
                 (wc   (legality-report-wave-count r))
                 (us   (legality-report-verify-us r)))
             (and (boolean? leg?)
                  (boolean? acy?)
                  (list? haz)
                  (list? bad)
                  (list? ndet)
                  (boolean? bok?)
                  (fixnum? wc) (fx>= wc 0)
                  (%non-neg-int? us)
                  (eq? leg?
                       (if (and acy? bok? (null? haz) (null? bad) (null? ndet))
                         #t
                         #f)))))
    #t
    #f))

(def (joint-cost-profile-valid? p) => :boolean
  (if (and (joint-cost-profile? p)
           (%non-neg-int? (joint-cost-profile-forward-us p))
           (%non-neg-int? (joint-cost-profile-setup-us p))
           (%non-neg-int? (joint-cost-profile-restore-us p))
           (%non-neg-int? (joint-cost-profile-replay-extra-us p))
           (%non-neg-int? (joint-cost-profile-suffix-us p))
           (%non-neg-int? (joint-cost-profile-pair-tax-keep-us p))
           (%non-neg-int? (joint-cost-profile-pair-tax-replay-us p))
           (%non-neg-int? (joint-cost-profile-base-pages p))
           (%non-neg-int? (joint-cost-profile-saved-pages p))
           (%non-neg-int? (joint-cost-profile-lane-pages-keep p))
           (%non-neg-int? (joint-cost-profile-lane-pages-replay p))
           (%non-neg-int? (joint-cost-profile-cold-peak-pages p))
           (exact-integer? (joint-cost-profile-budget-pages p))
           (> (joint-cost-profile-budget-pages p) 0))
    #t
    #f))

(def (joint-schedule-decision-valid? d) => :boolean
  (if (and (joint-schedule-decision? d)
           (let ((feas? (joint-schedule-decision-feasible? d))
                 (lay   (joint-schedule-decision-layout d))
                 (tot   (joint-schedule-decision-total-us d))
                 (pk    (joint-schedule-decision-peak-pages d)))
             (and (boolean? feas?)
                  (list? (joint-schedule-decision-width-choices d))
                  (boolean? (joint-schedule-decision-wait-for-orphan? d))
                  (%non-neg-int? pk)
                  (exact-integer? tot)
                  (if feas?
                    (and (symbol? lay) (hash-key? +cut-policy-set+ lay) (>= tot 0))
                    (and (eq? lay 'infeasible) (= tot -1))))))
    #t
    #f))

(def (metal-exec-plan-valid? p) => :boolean
  (if (and (metal-exec-plan? p)
           (let ((ok?  (metal-exec-plan-legality-ok? p))
                 (det  (metal-exec-plan-det-gemm p))
                 (pol  (metal-exec-plan-cut-policy p))
                 (wd   (metal-exec-plan-dispatch-width p)))
             (and (%non-empty-sym? (metal-exec-plan-program-name p))
                  (boolean? ok?)
                  (fixnum? det) (or (fx= det 0) (fx= det 1))
                  (fixnum? (metal-exec-plan-prefill-chunk p))
                  (fx> (metal-exec-plan-prefill-chunk p) 0)
                  (fixnum? (metal-exec-plan-max-batch p))
                  (fx> (metal-exec-plan-max-batch p) 0)
                  (fixnum? (metal-exec-plan-pack-group-width p))
                  (fx> (metal-exec-plan-pack-group-width p) 0)
                  (symbol? pol)
                  (if ok?
                    (hash-key? +cut-policy-set+ pol)
                    (or (hash-key? +cut-policy-set+ pol) (eq? pol 'infeasible)))
                  (symbol? wd) (hash-key? +dispatch-width-set+ wd)
                  (boolean? (metal-exec-plan-wait-for-orphan? p))
                  (fixnum? (metal-exec-plan-fused-region-count p))
                  (fx>= (metal-exec-plan-fused-region-count p) 0)
                  (fixnum? (metal-exec-plan-static-eliminated-ops p))
                  (fx>= (metal-exec-plan-static-eliminated-ops p) 0)
                  (fixnum? (metal-exec-plan-runtime-cut-count p))
                  (fx>= (metal-exec-plan-runtime-cut-count p) 0))))
    #t
    #f))

(define-type (TileTaskList @ Type.)
  .element?: (lambda (v) (and (list? v) (andmap (lambda (t) (tile-task-valid? t)) v))))

(define-type (BarrierEdgeList @ Type.)
  .element?: barrier-edge-list-valid?)

(define-type (WaveAssignmentList @ Type.)
  .element?: wave-assignment-list-valid?)

(define-type TileSchedulePlanType
  (.cc (Record backend-tier: [KernelBackendTier]
               deterministic-reduction?: [DeterminismFlag]
               acyclic?: [DeterminismFlag]
               task-count: [PositiveTileCount]
               barrier-edges: [BarrierEdgeList]
               execution-waves: [WaveAssignmentList])
       sealed: #t))

(define-type TileScheduleContractsType
  (.cc (Record tile-task: [Type])
       sealed: #t))

(define-type (SchedProgramType @ Type.)
  .element?: sched-program-valid?)

(define-type (SchedCursorType @ Type.)
  .element?: sched-cursor-valid?)

(define-type (SchedCursorOrFalseType @ Type.)
  .element?: (lambda (v) (or (not v) (sched-cursor-valid? v))))

(define-type (SchedOpOrFalseType @ Type.)
  .element?: (lambda (v) (or (not v) (sched-op-valid? v))))

(define-type (SchedCutType @ Type.)
  .element?: sched-cut-valid?)

(define-type (RegionFootprintRowType @ Type.)
  .element?: region-footprint-row-valid?)

(define-type (DemandWindowType @ Type.)
  .element?: demand-window-valid?)

(define-type (LegalityReportType @ Type.)
  .element?: legality-report-valid?)

(define-type (JointCostProfileType @ Type.)
  .element?: joint-cost-profile-valid?)

(define-type (JointScheduleDecisionType @ Type.)
  .element?: joint-schedule-decision-valid?)

(define-type (MetalExecPlanType @ Type.)
  .element?: metal-exec-plan-valid?)

(define-type TileScheduleScopeType
  (.cc (Record synthesize-megakernel-schedule:
               [(.cc Function. inputs: [TileTaskList] outputs: [TileSchedulePlanType])]
               tile-task-valid?:
               [(.cc Function. inputs: [Object] outputs: [DeterminismFlag])]
               prototypes: [Object]
               contracts: [TileScheduleContractsType]
               make-canonical-clause-program:
               [(.cc Function. inputs: [] optional: [Integer] outputs: [SchedProgramType])]
               make-mixed-family-decode-program:
               [(.cc Function. inputs: [] optional: [Integer] outputs: [SchedProgramType])]
               make-speculative-tree-program:
               [(.cc Function. inputs: [] optional: [Integer] outputs: [SchedProgramType])]
               find-cursor:
               [(.cc Function. inputs: [SchedProgramType Symbol] outputs: [SchedCursorOrFalseType])]
               inspect-cursor:
               [(.cc Function. inputs: [SchedProgramType SchedCursorType] outputs: [SchedOpOrFalseType])]
               inspect-region-footprint:
               [(.cc Function. inputs: [SchedProgramType] outputs: [(List RegionFootprintRowType)])]
               inspect-cuts:
               [(.cc Function. inputs: [SchedProgramType] outputs: [(List SchedCutType)])]
               sched-fuse-region:
               [(.cc Function. inputs: [SchedProgramType SchedCursorType SchedCursorType Symbol] outputs: [SchedProgramType])]
               sched-place-cut:
               [(.cc Function. inputs: [SchedProgramType SchedCursorType Symbol Symbol] outputs: [SchedProgramType])]
               sched-set-cut-policy:
               [(.cc Function. inputs: [SchedProgramType Symbol Symbol] outputs: [SchedProgramType])]
               sched-pack-shared-prefix:
               [(.cc Function. inputs: [SchedProgramType Integer] outputs: [SchedProgramType])]
               sched-select-tile:
               [(.cc Function. inputs: [SchedProgramType SchedCursorType Integer Integer] outputs: [SchedProgramType])]
               sched-set-dispatch-width:
               [(.cc Function. inputs: [SchedProgramType Symbol] outputs: [SchedProgramType])]
               verify-schedule-legality:
               [(.cc Function. inputs: [SchedProgramType] outputs: [LegalityReportType])]
               solve-joint-schedule:
               [(.cc Function. inputs: [JointCostProfileType (List DemandWindowType)] outputs: [JointScheduleDecisionType])]
               lower-schedule-to-metal-plan:
               [(.cc Function. inputs: [SchedProgramType JointScheduleDecisionType] outputs: [MetalExecPlanType])]
               pareto-tile-engine: [Object optional: #t]
               csr-dag-analyzer: [Object optional: #t])
       identity: 'tile-schedule/scope
       sealed: #t))

(for-each force-object
  (list TileTaskList
        BarrierEdgeList
        WaveAssignmentList
        TileSchedulePlanType
        TileScheduleContractsType
        SchedProgramType
        SchedCursorType
        SchedCursorOrFalseType
        SchedOpOrFalseType
        SchedCutType
        RegionFootprintRowType
        DemandWindowType
        LegalityReportType
        JointCostProfileType
        JointScheduleDecisionType
        MetalExecPlanType
        TileScheduleScopeType))
