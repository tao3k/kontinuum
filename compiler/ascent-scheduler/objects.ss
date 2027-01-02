;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Online Incremental Scheduler powered by Gerbil-Ascent (Datalog).
;;; Maintains live Continuation status, tool-wait ETA, KV block tiers, HBM
;;; pressure, and multi-node prefix locality incrementally to derive:
;;;   - HBM offload (long-ETA suspended continuations under pressure)
;;;   - Predictive HBM prefetch (tool ETA <= 100ms before resume)
;;;   - Instant pruned-branch KV reclaim
;;;   - Prefix-affine multi-node Decode routing & overload spillover migration

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :gerbil-ascent/program/api
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export +status-ready+
        +status-suspended+
        +status-pruned+
        +tier-hbm+
        +tier-dram+
        +tier-rdma+
        (struct-out ascent-scheduler)
        create-ascent-scheduler
        scheduler-update!
        scheduler-query-plan
        scheduler-query-invalidated
        scheduler-query-wave-formation
        benchmark-ascent-incremental-ticks)

(def +status-ready+ 0)
(def +status-suspended+ 1)
(def +status-pruned+ 2)

(def +tier-hbm+ 0)
(def +tier-dram+ 1)
(def +tier-rdma+ 2)

(def (make-scheduler-program)
  (relational-program
   ;; Base EDB facts updated incrementally via transactions:
   (relation cont_status (cid status) '())
   (relation cont_eta (cid eta_ms) '())
   (relation cont_kv (cid block_id) '())
   (relation cont_prefix (cid prefix_id) '())
   (relation block_tier (block_id tier) '())
   (relation hbm_pressure (active) '())
   ;; Multi-node prefix-locality & load relations:
   (relation node_prefix (node_id prefix_id) '())
   (relation node_load (node_id active_count) '())
   (relation node_cap (node_id max_count) '())
   ;; Live fact dependency & mid-flight invalidation relations (P0 Quint model):
   (relation branch_fact_dep (cid fact_id) '())
   (relation fact_invalidated (fact_id) '())
   ;; Phase G queue-level DAG wait-dependency, lineage clustering, & SLA relations:
   (relation cont_waits_on (cid dep_cid) '())
   (relation cont_sla_slack (cid slack_ms) '())
   (relation cont_overlap (cid high_flag) '())
   (relation cont_lineage (cid spine_id) '())

   ;; Derived IDB scheduling decisions:
   (relation offload_block (cid block_id))
   (relation prefetch_block (cid block_id))
   (relation reclaim_block (cid block_id))
   (relation runnable_cont (cid))
   (relation node_has_headroom (node_id))
   (relation node_overloaded (node_id))
   (relation route_affine (cid node_id))
   (relation route_spillover (cid src_node dst_node))
   (relation invalidate_branch (cid fact_id))
   ;; Phase G derived relational wave-formation decisions:
   (relation invalidated_cont (cid))
   (relation dep_blocked (cid))
   (relation wave_admissible (cid))
   (relation sla_urgent (cid))
   (relation lineage_mate (cid1 cid2 spine_id))
   (relation wave_lineage_member (cid spine_id))
   (relation spec_eligible (cid))

   ;; Rule 1: Under HBM pressure, offload HBM blocks of suspended continuations
   ;; whose tool ETA is still >= 500 ms (checked Ascent `<`: 499 < eta).
   (rule (offload_block ?c ?b)
     (hbm_pressure 1)
     (cont_status ?c 1)
     (cont_eta ?c ?eta)
     (where (< 499 ?eta))
     (cont_kv ?c ?b)
     (block_tier ?b 0))

   ;; Rule 2: Predictive Prefetch! When a suspended continuation's tool is
   ;; about to finish (eta <= 100 ms -> eta < 101) and its KV blocks were
   ;; offloaded (tier > 0 -> 0 < tier), proactively pull blocks back into HBM.
   (rule (prefetch_block ?c ?b)
     (cont_status ?c 1)
     (cont_eta ?c ?eta)
     (where (< ?eta 101))
     (cont_kv ?c ?b)
     (block_tier ?b ?t)
     (where (< 0 ?t)))

   ;; Rule 3: Immediately reclaim KV blocks owned by pruned continuations.
   (rule (reclaim_block ?c ?b)
     (cont_status ?c 2)
     (cont_kv ?c ?b))

   ;; Rule 4: Ready continuations eligible for immediate GPU batching.
   (rule (runnable_cont ?c)
     (cont_status ?c 0))

   ;; Rule 5: Node capacity headroom vs overload classification.
   (rule (node_has_headroom ?n)
     (node_load ?n ?l)
     (node_cap ?n ?cap)
     (where (< ?l ?cap)))

   (rule (node_overloaded ?n)
     (node_load ?n ?l)
     (node_cap ?n ?cap)
     (not (node_has_headroom ?n)))

   ;; Rule 6: Prefix-affine routing — route ready continuation to a node that
   ;; already holds its KV prefix and has capacity headroom (zero KV transfer).
   (rule (route_affine ?c ?n)
     (cont_status ?c 0)
     (cont_prefix ?c ?p)
     (node_prefix ?n ?p)
     (node_has_headroom ?n))

   ;; Rule 7: Overload spillover & KV migration — when a prefix-holding node
   ;; is overloaded, derive a migration target node with available headroom.
   (rule (route_spillover ?c ?src ?dst)
     (cont_status ?c 0)
     (cont_prefix ?c ?p)
     (node_prefix ?src ?p)
     (node_overloaded ?src)
     (node_has_headroom ?dst))

   ;; Rule 8: Selective mid-flight fact invalidation (P0 Quint `mutateFact`).
   ;; Marks ONLY ready/decoding continuations bound to an invalidated fact;
   ;; unaffected branches continue without disturbance.
   (rule (invalidate_branch ?c ?f)
     (cont_status ?c 0)
     (branch_fact_dep ?c ?f)
     (fact_invalidated ?f))

   (rule (invalidated_cont ?c)
     (invalidate_branch ?c ?f))

   ;; Rule 9: Transitive DAG dependency blocking (`cont_waits_on`).
   ;; Any continuation waiting on an active/suspended (or transitively blocked)
   ;; producer is excluded from the current execution wave.
   (rule (dep_blocked ?c)
     (cont_waits_on ?c ?d)
     (cont_status ?d 0))

   (rule (dep_blocked ?c)
     (cont_waits_on ?c ?d)
     (cont_status ?d 1))

   (rule (dep_blocked ?c)
     (cont_waits_on ?c ?d)
     (dep_blocked ?d))

   ;; Rule 10: Admissible wave members (ready, dependency-unblocked, fact-valid).
   (rule (wave_admissible ?c)
     (cont_status ?c 0)
     (not (dep_blocked ?c))
     (not (invalidated_cont ?c)))

   ;; Rule 11: Tight-SLA urgency guard (Quint Spec #11 `invSlaGuardNoOverload`):
   ;; requests with slack < 150 ms must not be delayed behind heavy speculative waves.
   (rule (sla_urgent ?c)
     (wave_admissible ?c)
     (cont_sla_slack ?c ?s)
     (where (< ?s 150)))

   ;; Rule 12: Shared-spine lineage clustering for M1/M3 coalesced FlashGQA waves.
   (rule (lineage_mate ?c1 ?c2 ?sp)
     (wave_admissible ?c1)
     (wave_admissible ?c2)
     (cont_lineage ?c1 ?sp)
     (cont_lineage ?c2 ?sp)
     (where (< ?c1 ?c2)))

   (rule (wave_lineage_member ?c ?sp)
     (lineage_mate ?c ?other ?sp))

   (rule (wave_lineage_member ?c ?sp)
     (lineage_mate ?other ?c ?sp))

   ;; Rule 13: Heterogeneous per-request speculative eligibility (Quint Spec #11):
   ;; admissible, structurally overlapping, and not blocked by tight-SLA protection.
   (rule (spec_eligible ?c)
     (wave_admissible ?c)
     (cont_overlap ?c 1)
     (not (sla_urgent ?c)))

   (limits 1024 8192 32768)))

(def %ascent-sched-prog-gate (make-completion-fifo-gate 'ascent-sched-prog))
(def %ascent-sched-prog-box (make-atomic-box #f))

(def (%open-cached-scheduler-session)
  (with-completion-fifo-gate %ascent-sched-prog-gate
    (let ((prog (or (atomic-box-ref %ascent-sched-prog-box (memory-order acquire))
                    (let ((p (make-scheduler-program)))
                      (atomic-box-set! %ascent-sched-prog-box p (memory-order release))
                      p))))
      (relational-open-program-session prog))))

;; Frozen plain-Scheme query snapshot published with release ordering so
;; concurrent readers NEVER touch mutable Ascent session or POO slot caches.
(defstruct %scheduler-snapshot
  ((plan-alist       : :list)
   (wave-alist       : :list)
   (invalidate-rows  : :list))
  final: #t
  id: tao3k/kontinuum#ascent-scheduler-snapshot)

(def (%materialize-scheduler-snapshot res)
  => %scheduler-snapshot
  (let ((inv-rows (relational-program-query res 'invalidate_branch)))
    (make-%scheduler-snapshot
      `((runnable . ,(relational-program-query res 'runnable_cont))
        (offload . ,(relational-program-query res 'offload_block))
        (prefetch . ,(relational-program-query res 'prefetch_block))
        (reclaim . ,(relational-program-query res 'reclaim_block))
        (route-affine . ,(relational-program-query res 'route_affine))
        (route-spillover . ,(relational-program-query res 'route_spillover))
        (invalidate-branch . ,inv-rows))
      `((admissible . ,(relational-program-query res 'wave_admissible))
        (dep-blocked . ,(relational-program-query res 'dep_blocked))
        (sla-urgent . ,(relational-program-query res 'sla_urgent))
        (lineage-members . ,(relational-program-query res 'wave_lineage_member))
        (spec-eligible . ,(relational-program-query res 'spec_eligible)))
      inv-rows)))

(defstruct ascent-scheduler
  ((session      : :object)
   (last-result  : :object)
   (snapshot-box : :object)
   (update-gate  : :object))
  id: tao3k/kontinuum#ascent-scheduler
  transparent: #t
  final: #t)

(def (create-ascent-scheduler)
  => ascent-scheduler
  (let* ((sess (:- (%open-cached-scheduler-session) :object))
         (res  (relational-program-session-run sess))
         (snap (%materialize-scheduler-snapshot res)))
    (make-ascent-scheduler
      sess res (make-atomic-box snap) (make-completion-fifo-gate 'ascent-scheduler-update))))

(def (%validate-scheduler-row! rel row)
  (unless (list? row)
    (error "scheduler-update!: relation row must be a list" rel row))
  (let ((unary? (memq rel '(hbm_pressure fact_invalidated))))
    (unless (fx= (length row) (if unary? 1 2))
      (error "scheduler-update!: relation row arity mismatch" rel row))
    (for-each
      (lambda (v)
        (unless (fixnum? v)
          (error "scheduler-update!: relation tuple elements must be fixnums" rel row)))
      row)
    (case rel
      ((cont_status)
       (let ((st (cadr row)))
         (unless (or (fx= st +status-ready+)
                     (fx= st +status-suspended+)
                     (fx= st +status-pruned+))
           (error "scheduler-update!: invalid cont_status code" row))))
      ((block_tier)
       (let ((tr (cadr row)))
         (unless (or (fx= tr +tier-hbm+)
                     (fx= tr +tier-dram+)
                     (fx= tr +tier-rdma+))
           (error "scheduler-update!: invalid block_tier code" row))))
      ((hbm_pressure)
       (let ((fl (car row)))
         (unless (or (fx= fl 0) (fx= fl 1))
           (error "scheduler-update!: invalid hbm_pressure flag" row))))
      ((cont_overlap)
       (let ((fl (cadr row)))
         (unless (or (fx= fl 0) (fx= fl 1))
           (error "scheduler-update!: invalid cont_overlap flag" row))))
      ((cont_eta node_load cont_sla_slack)
       (when (fx< (cadr row) 0)
         (error "scheduler-update!: negative metric value rejected" rel row)))
      ((node_cap)
       (when (fx<= (cadr row) 0)
         (error "scheduler-update!: node_cap must be positive" row)))
      ((cont_kv cont_prefix node_prefix branch_fact_dep fact_invalidated cont_waits_on cont_lineage)
       (void))
      (else
       (error "scheduler-update!: unknown scheduler EDB relation" rel)))))

(def (%validate-scheduler-replacements! replacements)
  (unless (list? replacements)
    (error "scheduler-update!: replacements must be an alist" replacements))
  (for-each
    (lambda (entry)
      (unless (and (pair? entry) (symbol? (car entry)) (list? (cdr entry)))
        (error "scheduler-update!: malformed relation replacement entry" entry))
      (let ((rel  (car entry))
            (rows (cdr entry)))
        (unless (memq rel '(cont_status cont_eta cont_kv cont_prefix block_tier hbm_pressure
                            node_prefix node_load node_cap branch_fact_dep fact_invalidated
                            cont_waits_on cont_sla_slack cont_overlap cont_lineage))
          (error "scheduler-update!: unknown scheduler EDB relation" rel))
        (for-each (lambda (row) (%validate-scheduler-row! rel row)) rows)))
    replacements))

(def (scheduler-update! (sched : ascent-scheduler) (replacements : :list))
  (%validate-scheduler-replacements! replacements)
  (using (s sched :- ascent-scheduler)
    (with-completion-fifo-gate s.update-gate
      (relational-program-transaction! s.session replacements)
      (let* ((res  (relational-program-session-run s.session))
             (snap (%materialize-scheduler-snapshot res)))
        (set! s.last-result res)
        (atomic-box-set! s.snapshot-box snap (memory-order release))
        res))))

(def (scheduler-query-plan (sched : ascent-scheduler))
  => :list
  (using (s sched :- ascent-scheduler)
    (let ((snap (:- (atomic-box-ref s.snapshot-box (memory-order acquire)) %scheduler-snapshot)))
      (%scheduler-snapshot-plan-alist snap))))

;;; Bound selective query returning ONLY continuation IDs invalidated by `fact-id`.
(def (scheduler-query-invalidated (sched : ascent-scheduler) (fact-id : :fixnum))
  => :list
  (using (s sched :- ascent-scheduler)
    (let* ((snap (:- (atomic-box-ref s.snapshot-box (memory-order acquire)) %scheduler-snapshot))
           (rows (%scheduler-snapshot-invalidate-rows snap)))
      (let lp ((rs rows :- :list) (acc '() :- :list))
        => :list
        (if (null? rs)
          (reverse acc)
          (let ((row (car rs)))
            (lp (cdr rs)
                (if (and (pair? row) (pair? (cdr row)) (= (cadr row) fact-id))
                  (cons (car row) acc)
                  acc))))))))

;;; Query relational queue-level wave formation (admissibility, transitive
;;; DAG blocking, shared-spine lineage clusters, SLA urgency, and heterogeneous
;;; speculative eligibility) wait-free via frozen atomic snapshot.
(def (scheduler-query-wave-formation (sched : ascent-scheduler))
  => :list
  (using (s sched :- ascent-scheduler)
    (let ((snap (:- (atomic-box-ref s.snapshot-box (memory-order acquire)) %scheduler-snapshot)))
      (%scheduler-snapshot-wave-alist snap))))

;;; Benchmark retained incremental Gerbil-Ascent session over N live cluster ticks.
(def (benchmark-ascent-incremental-ticks (num-ticks : :fixnum := 40) (num-conts : :fixnum := 12))
  => :list
  (when (or (fx<= num-ticks 0) (fx<= num-conts 0))
    (error "benchmark-ascent-incremental-ticks: num-ticks and num-conts must be positive"
           num-ticks num-conts))
  (let* ((sched (create-ascent-scheduler))
         (t0 (host-clock-now-s))
         (affine-total 0)
         (spillover-total 0)
         (offload-total 0)
         (prefetch-total 0)
         (reclaim-total 0))
    ;; Seed static cluster node topology & prefix residency once:
    ;; Node 1 holds prefix 100 (cap 8); Node 2 holds prefix 200 (cap 8); Node 3 is spare decode (cap 16).
    (scheduler-update!
      sched
      `((node_cap . ((1 8) (2 8) (3 16)))
        (node_prefix . ((1 100) (2 200)))))
    (let loop ((tick 0))
      (when (< tick num-ticks)
        (let* ((spike? (= (modulo tick 5) 0))
               (n1-load (if spike? 9 4))
               (status-rows '())
               (eta-rows '())
               (kv-rows '())
               (prefix-rows '())
               (tier-rows '()))
          (let cloop ((c 1))
            (when (<= c num-conts)
              (let* ((phase (modulo (+ c tick) 4))
                     (st (cond ((= phase 0) +status-ready+)
                               ((= phase 3) +status-pruned+)
                               (else +status-suspended+)))
                     (eta (if (= phase 1) 800 50))
                     (tier (if (= phase 2) +tier-dram+ +tier-hbm+))
                     (pfx (if (even? c) 100 200)))
                (set! status-rows (cons (list c st) status-rows))
                (set! eta-rows (cons (list c eta) eta-rows))
                (set! kv-rows (cons (list c c) kv-rows))
                (set! prefix-rows (cons (list c pfx) prefix-rows))
                (set! tier-rows (cons (list c tier) tier-rows))
                (cloop (+ c 1)))))
          (scheduler-update!
            sched
            `((cont_status . ,status-rows)
              (cont_eta . ,eta-rows)
              (cont_kv . ,kv-rows)
              (cont_prefix . ,prefix-rows)
              (block_tier . ,tier-rows)
              (node_load . ((1 ,n1-load) (2 3) (3 2)))
              (hbm_pressure . ((1)))))
          (let ((plan (scheduler-query-plan sched)))
            (set! affine-total (+ affine-total (length (cdr (assq 'route-affine plan)))))
            (set! spillover-total (+ spillover-total (length (cdr (assq 'route-spillover plan)))))
            (set! offload-total (+ offload-total (length (cdr (assq 'offload plan)))))
            (set! prefetch-total (+ prefetch-total (length (cdr (assq 'prefetch plan)))))
            (set! reclaim-total (+ reclaim-total (length (cdr (assq 'reclaim plan)))))))
        (loop (+ tick 1))))
    (let* ((elapsed-s (max 0.000001 (- (host-clock-now-s) t0)))
           (us-per-tick (/ (* elapsed-s 1000000.0) (exact->inexact num-ticks))))
      `((ticks . ,num-ticks)
        (continuations-per-tick . ,num-conts)
        (elapsed-ms . ,(* elapsed-s 1000.0))
        (us-per-tick . ,us-per-tick)
        (affine-routes . ,affine-total)
        (spillover-migrations . ,spillover-total)
        (offloads . ,offload-total)
        (prefetches . ,prefetch-total)
        (reclaims . ,reclaim-total)))))
