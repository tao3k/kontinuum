;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Embedded `:gerbil-ascent` Stratified Semi-Naive Datalog
;;; Workflow-DAG Schedule Verifier, Transitive Blocker Propagator & Ready-Frontier
;;; Engine (`server/delimited-control/ascent-workflow-planner.ss`, ADR-0176,
;;; REQ-JPROTO-86).
;;;
;;; ZERO C/FFI imports. Compiles and caches two stratified `:gerbil-ascent`
;;; Datalog fixpoint programs:
;;;   1. Workflow Schedule Verification Kernel (`ascent-verify-workflow-schedule`):
;;;      - Computes pre-break transitive closure (`pre_reach`) and exact cycle
;;;        membership (`pre_cycle`) for 1:1 parity against Tarjan SCC.
;;;      - Proves post-break strict acyclicity (`post_cycle` == empty).
;;;      - Proves strict topological precedence (`sched_precedes` over O(V)
;;;        adjacent `sched_before` links + stratified `order_violation` == empty
;;;        and `missing_task` == empty).
;;;      - Enforces transitive tenant delegation & cross-tenant isolation via
;;;        stratified `tenant_violation` == empty.
;;;   2. Live Ready-Frontier & Failure Taint Kernel (`ascent-workflow-ready-frontier`):
;;;      - Propagates `failed_task` transitively through `dep_reach` into
;;;        `blocked_task`.
;;;      - Computes exact stratified `unmet_dep` and `ready_task` frontiers.

(import :gerbil-ascent/program/api
        :std/sync/atomic
        :std/sync/mutex-guard
        :tao3k/kontinuum/server/http-plane/route-contract)

(export ascent-verify-workflow-schedule
        ascent-workflow-ready-frontier)

(def (%make-workflow-schedule-program)
  (relational-program
    ;; Base EDB relations (integer-interned task & u32 tenant IDs)
    (relation task_node (u) '())
    (relation pre_edge (u dep) '())
    (relation post_edge (u dep) '())
    (relation scheduled_task (u) '())
    (relation sched_before (a b) '())
    (relation known_tenant (t) '())
    (relation task_tenant (u t) '())
    (relation tenant_delegates (owner reader) '())

    ;; Derived IDB relations (semi-naive fixpoint + stratified negation)
    (relation pre_reach (u v))
    (relation pre_cycle (u))
    (relation post_reach (u v))
    (relation post_cycle (u))
    (relation sched_precedes (a b))
    (relation missing_task (u))
    (relation order_violation (u dep))
    (relation tenant_auth (owner reader))
    (relation tenant_violation (u dep))

    ;; 1. Pre-break reachability & exact cycle set
    (rule (pre_reach ?u ?v)
      (pre_edge ?u ?v))
    (rule (pre_reach ?u ?w)
      (pre_reach ?u ?v)
      (pre_edge ?v ?w))
    (rule (pre_cycle ?u)
      (pre_reach ?u ?u))

    ;; 2. Post-break reachability & strict acyclicity proof
    (rule (post_reach ?u ?v)
      (post_edge ?u ?v))
    (rule (post_reach ?u ?w)
      (post_reach ?u ?v)
      (post_edge ?v ?w))
    (rule (post_cycle ?u)
      (post_reach ?u ?u))

    ;; 3. O(V) schedule chain -> transitive strict precedence -> stratified order check
    (rule (sched_precedes ?a ?b)
      (sched_before ?a ?b))
    (rule (sched_precedes ?a ?c)
      (sched_precedes ?a ?b)
      (sched_before ?b ?c))
    (rule (missing_task ?u)
      (task_node ?u)
      (not (scheduled_task ?u)))
    (rule (order_violation ?u ?dep)
      (post_edge ?u ?dep)
      (not (sched_precedes ?dep ?u)))

    ;; 4. Transitive tenant authorization & stratified cross-tenant dependency guard
    (rule (tenant_auth ?t ?t)
      (known_tenant ?t))
    (rule (tenant_auth ?owner ?reader)
      (tenant_delegates ?owner ?reader))
    (rule (tenant_auth ?owner ?reader)
      (tenant_delegates ?owner ?mid)
      (tenant_auth ?mid ?reader))
    (rule (tenant_violation ?u ?dep)
      (post_edge ?u ?dep)
      (task_tenant ?u ?tu)
      (task_tenant ?dep ?td)
      (not (tenant_auth ?td ?tu)))

    (limits 4096 32768 131072)))

(def (%make-workflow-frontier-program)
  (relational-program
    ;; Base EDB relations
    (relation task_node (u) '())
    (relation dep_edge (u dep) '())
    (relation completed_task (u) '())
    (relation failed_task (u) '())

    ;; Derived IDB relations
    (relation dep_reach (u v))
    (relation blocked_task (u))
    (relation unmet_dep (u))
    (relation ready_task (u))

    ;; Transitive dependency closure (`u` depends transitively on `v`)
    (rule (dep_reach ?u ?v)
      (dep_edge ?u ?v))
    (rule (dep_reach ?u ?w)
      (dep_reach ?u ?v)
      (dep_edge ?v ?w))

    ;; Any task transitively depending on a failed task is blocked
    (rule (blocked_task ?u)
      (dep_reach ?u ?f)
      (failed_task ?f))

    ;; Any task with at least one uncompleted direct prerequisite has an unmet dep
    (rule (unmet_dep ?u)
      (dep_edge ?u ?d)
      (not (completed_task ?d)))

    ;; Stratified exact ready frontier: pending, non-failed, non-blocked, all deps complete
    (rule (ready_task ?u)
      (task_node ?u)
      (not (completed_task ?u))
      (not (failed_task ?u))
      (not (blocked_task ?u))
      (not (unmet_dep ?u)))

    (limits 4096 32768 131072)))

(def %wf-sched-mu (make-mutex 'kont-ascent-wf-sched))
(def %wf-sched-prog (make-atomic-box #f))
(def %wf-front-mu (make-mutex 'kont-ascent-wf-front))
(def %wf-front-prog (make-atomic-box #f))

(def (%get-workflow-schedule-program)
  (or (atomic-box-ref %wf-sched-prog (memory-order acquire))
      (with-owned-mutex-wait %wf-sched-mu
        (or (atomic-box-ref %wf-sched-prog (memory-order acquire))
            (let ((prog (%make-workflow-schedule-program)))
              (atomic-box-set! %wf-sched-prog prog (memory-order release))
              prog)))))

(def (%get-workflow-frontier-program)
  (or (atomic-box-ref %wf-front-prog (memory-order acquire))
      (with-owned-mutex-wait %wf-front-mu
        (or (atomic-box-ref %wf-front-prog (memory-order acquire))
            (let ((prog (%make-workflow-frontier-program)))
              (atomic-box-set! %wf-front-prog prog (memory-order release))
              prog)))))

(def (%valid-task-id? x) => :boolean
  (if (or (and (string? x) (fx> (string-length x) 0))
          (symbol? x))
    #t #f))

(def (%valid-u32-tenant? x) => :boolean
  (if (and (integer? x) (exact? x) (>= x 1) (<= x +rc-max-u32+))
    #t #f))

(def (%valid-id-list? xs) => :boolean
  (if (and (list? xs) (andmap %valid-task-id? xs)) #t #f))

(def (%valid-edge-pairs? xs) => :boolean
  (if (and (list? xs)
           (andmap (lambda (e) (and (pair? e) (%valid-task-id? (car e)) (%valid-task-id? (cdr e)))) xs))
    #t #f))

(def (%valid-tenant-pairs? xs) => :boolean
  (if (and (list? xs)
           (andmap (lambda (e) (and (pair? e) (%valid-task-id? (car e)) (%valid-u32-tenant? (cdr e)))) xs))
    #t #f))

(def (%valid-delegation-pairs? xs) => :boolean
  (if (and (list? xs)
           (andmap (lambda (e) (and (pair? e) (%valid-u32-tenant? (car e)) (%valid-u32-tenant? (cdr e)))) xs))
    #t #f))

;; Verify a workflow schedule via compiled `:gerbil-ascent` Stratified Semi-Naive Datalog.
;;   - `task-ids`: list of unique task IDs (non-empty strings or symbols)
;;   - `pre-edges`: list of `(task-id . dep-id)` edges BEFORE cycle breaking
;;   - `post-edges`: list of `(task-id . dep-id)` edges AFTER cycle breaking
;;   - `ordered-ids`: scheduled execution order `(t_0 t_1 ... t_{n-1})`
;;   - `tenants:`: optional list of `(task-id . u32-tenant-id)`
;;   - `delegations:`: optional list of `(owner-tenant . reader-tenant)`
;; Returns `(values ok? report-alist)` failing closed on malformed inputs,
;; duplicate/missing tasks, residual post-break cycles, topological order
;; violations, or unauthorized cross-tenant dependencies.
(def (ascent-verify-workflow-schedule task-ids pre-edges post-edges ordered-ids
                                      tenants: (tenants '())
                                      delegations: (dels '()))
  (cond
   ((or (not (%valid-id-list? task-ids)) (null? task-ids))
    (values #f `((ok? . #f) (error . invalid-task-ids))))
   ((not (%valid-edge-pairs? pre-edges))
    (values #f `((ok? . #f) (error . invalid-pre-edges))))
   ((not (%valid-edge-pairs? post-edges))
    (values #f `((ok? . #f) (error . invalid-post-edges))))
   ((not (%valid-id-list? ordered-ids))
    (values #f `((ok? . #f) (error . invalid-ordered-ids))))
   ((not (%valid-tenant-pairs? tenants))
    (values #f `((ok? . #f) (error . invalid-task-tenants))))
   ((not (%valid-delegation-pairs? dels))
    (values #f `((ok? . #f) (error . invalid-tenant-delegations))))
   (else
    (let* ((id->num   (make-hash-table))
           (num->id   (make-hash-table))
           (next-num  1)
           (dup-task? #f)
           (task-rows
             (let lp ((xs task-ids) (acc '()))
               (if (null? xs)
                 (reverse acc)
                 (let ((tid (car xs)))
                   (if (hash-get id->num tid)
                     (begin (set! dup-task? #t) (lp (cdr xs) acc))
                     (let ((n next-num))
                       (set! next-num (fx+ n 1))
                       (hash-put! id->num tid n)
                       (hash-put! num->id n tid)
                       (lp (cdr xs) (cons (list n) acc))))))))
           (seen-ord  (make-hash-table))
           (dup-ord?  #f)
           (unk-ord?  #f)
           (ord-nums
             (let lp ((xs ordered-ids) (acc '()))
               (if (null? xs)
                 (reverse acc)
                 (let* ((tid (car xs))
                        (num (hash-get id->num tid)))
                   (cond
                    ((not num)
                     (set! unk-ord? #t)
                     (lp (cdr xs) acc))
                    ((hash-get seen-ord num)
                     (set! dup-ord? #t)
                     (lp (cdr xs) acc))
                    (else
                     (hash-put! seen-ord num #t)
                     (lp (cdr xs) (cons num acc)))))))))
      (if (or dup-task? dup-ord? unk-ord?)
        (values #f `((ok? . #f)
                     (error . ,(cond (dup-task? 'duplicate-task-id)
                                     (dup-ord?  'duplicate-scheduled-task)
                                     (else      'unknown-scheduled-task)))))
        (let* ((map-edges
                 (lambda (es)
                   (let lp ((rem es) (acc '()))
                     (if (null? rem)
                       (reverse acc)
                       (let* ((u (hash-get id->num (caar rem)))
                              (d (hash-get id->num (cdar rem))))
                         (if (and u d)
                           (lp (cdr rem) (cons (list u d) acc))
                           (lp (cdr rem) acc)))))))
               (pre-rows  (map-edges pre-edges))
               (post-rows (map-edges post-edges))
               (sch-rows  (map list ord-nums))
               (bef-rows
                 (let lp ((xs ord-nums) (acc '()))
                   (if (or (null? xs) (null? (cdr xs)))
                     (reverse acc)
                     (lp (cdr xs) (cons (list (car xs) (cadr xs)) acc)))))
               (known-t   (make-hash-table))
               (tt-rows
                 (let lp ((ts tenants) (acc '()))
                   (if (null? ts)
                     (reverse acc)
                     (let* ((u (hash-get id->num (caar ts)))
                            (t (cdar ts)))
                       (if u
                         (begin
                           (hash-put! known-t t #t)
                           (lp (cdr ts) (cons (list u t) acc)))
                         (lp (cdr ts) acc))))))
               (del-rows
                 (map (lambda (d)
                        (hash-put! known-t (car d) #t)
                        (hash-put! known-t (cdr d) #t)
                        (list (car d) (cdr d)))
                      dels))
               (kt-rows   (map list (hash-keys known-t)))
               (prog      (%get-workflow-schedule-program))
               (sess      (relational-open-program-session prog)))
          (relational-program-transaction!
            sess
            `((task_node        . ,task-rows)
              (pre_edge         . ,pre-rows)
              (post_edge        . ,post-rows)
              (scheduled_task   . ,sch-rows)
              (sched_before     . ,bef-rows)
              (known_tenant     . ,kt-rows)
              (task_tenant      . ,tt-rows)
              (tenant_delegates . ,del-rows)))
          (let* ((res    (relational-program-session-run sess))
                 (pre-c  (map (lambda (r) (hash-get num->id (car r)))
                              (relational-program-query res 'pre_cycle)))
                 (post-c (map (lambda (r) (hash-get num->id (car r)))
                              (relational-program-query res 'post_cycle)))
                 (miss   (map (lambda (r) (hash-get num->id (car r)))
                              (relational-program-query res 'missing_task)))
                 (ord-v  (map (lambda (r) (cons (hash-get num->id (car r))
                                                (hash-get num->id (cadr r))))
                              (relational-program-query res 'order_violation)))
                 (ten-v  (map (lambda (r) (cons (hash-get num->id (car r))
                                                (hash-get num->id (cadr r))))
                              (relational-program-query res 'tenant_violation)))
                 (ok?    (and (null? post-c)
                              (null? miss)
                              (null? ord-v)
                              (null? ten-v))))
            (values ok?
                    `((ok?               . ,ok?)
                      (ascent-engine     . "gerbil-ascent-semi-naive")
                      (was-cyclic        . ,(not (null? pre-c)))
                      (pre-cycle-nodes   . ,pre-c)
                      (post-cycle-nodes  . ,post-c)
                      (missing-tasks     . ,miss)
                      (order-violations  . ,ord-v)
                      (tenant-violations . ,ten-v))))))))))

;; Compute live stratified ready-frontier & transitive failure-blocked cone over
;; a workflow DAG (`dep-edges` = list of `(task-id . dep-id)`).
;; Returns `(values ok? frontier-alist)` failing closed on malformed inputs.
(def (ascent-workflow-ready-frontier task-ids dep-edges completed-ids failed-ids)
  (cond
   ((or (not (%valid-id-list? task-ids)) (null? task-ids))
    (values #f `((ok? . #f) (error . invalid-task-ids))))
   ((not (%valid-edge-pairs? dep-edges))
    (values #f `((ok? . #f) (error . invalid-dep-edges))))
   ((not (%valid-id-list? completed-ids))
    (values #f `((ok? . #f) (error . invalid-completed-ids))))
   ((not (%valid-id-list? failed-ids))
    (values #f `((ok? . #f) (error . invalid-failed-ids))))
   (else
    (let* ((id->num  (make-hash-table))
           (num->id  (make-hash-table))
           (next-num 1)
           (t-rows   '()))
      (for-each
        (lambda (tid)
          (unless (hash-get id->num tid)
            (let ((n next-num))
              (set! next-num (fx+ n 1))
              (hash-put! id->num tid n)
              (hash-put! num->id n tid)
              (set! t-rows (cons (list n) t-rows)))))
        task-ids)
      (let* ((e-rows
               (let lp ((es dep-edges) (acc '()))
                 (if (null? es)
                   (reverse acc)
                   (let ((u (hash-get id->num (caar es)))
                         (d (hash-get id->num (cdar es))))
                     (if (and u d)
                       (lp (cdr es) (cons (list u d) acc))
                       (lp (cdr es) acc))))))
             (c-rows
               (let lp ((cs completed-ids) (acc '()))
                 (if (null? cs)
                   (reverse acc)
                   (let ((u (hash-get id->num (car cs))))
                     (if u (lp (cdr cs) (cons (list u) acc)) (lp (cdr cs) acc))))))
             (f-rows
               (let lp ((fs failed-ids) (acc '()))
                 (if (null? fs)
                   (reverse acc)
                   (let ((u (hash-get id->num (car fs))))
                     (if u (lp (cdr fs) (cons (list u) acc)) (lp (cdr fs) acc))))))
             (prog (%get-workflow-frontier-program))
             (sess (relational-open-program-session prog)))
        (relational-program-transaction!
          sess
          `((task_node      . ,(reverse t-rows))
            (dep_edge       . ,e-rows)
            (completed_task . ,c-rows)
            (failed_task    . ,f-rows)))
        (let* ((res   (relational-program-session-run sess))
               (rdy   (map (lambda (r) (hash-get num->id (car r)))
                           (relational-program-query res 'ready_task)))
               (blk   (map (lambda (r) (hash-get num->id (car r)))
                           (relational-program-query res 'blocked_task)))
               (unmet (map (lambda (r) (hash-get num->id (car r)))
                           (relational-program-query res 'unmet_dep))))
          (values #t
                  `((ok?            . #t)
                    (ascent-engine  . "gerbil-ascent-semi-naive")
                    (ready-tasks    . ,rdy)
                    (blocked-tasks  . ,blk)
                    (unmet-tasks    . ,unmet)))))))))
