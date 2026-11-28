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

(import :gerbil-ascent/program/api)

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

   (limits 1024 8192 32768)))

(defstruct ascent-scheduler
  ((session     : :t)
   (last-result : :t))
  id: tao3k/kontinuum#ascent-scheduler
  transparent: #t
  final: #t)

(def (create-ascent-scheduler)
  => ascent-scheduler
  (let* ((prog (make-scheduler-program))
         (sess (relational-open-program-session prog))
         (res (relational-program-session-run sess)))
    (make-ascent-scheduler sess res)))

(def (scheduler-update! (sched : ascent-scheduler) (replacements : :list))
  (using (s sched :- ascent-scheduler)
    (relational-program-transaction! s.session replacements)
    (let ((res (relational-program-session-run s.session)))
      (set! s.last-result res)
      res)))

(def (scheduler-query-plan (sched : ascent-scheduler))
  => :list
  (using (s sched :- ascent-scheduler)
    (let ((res s.last-result))
      `((runnable . ,(relational-program-query res 'runnable_cont))
        (offload . ,(relational-program-query res 'offload_block))
        (prefetch . ,(relational-program-query res 'prefetch_block))
        (reclaim . ,(relational-program-query res 'reclaim_block))
        (route-affine . ,(relational-program-query res 'route_affine))
        (route-spillover . ,(relational-program-query res 'route_spillover))
        (invalidate-branch . ,(relational-program-query res 'invalidate_branch))))))

;;; Bound selective query returning ONLY continuation IDs invalidated by `fact-id`.
(def (scheduler-query-invalidated (sched : ascent-scheduler) (fact-id : :fixnum))
  => :list
  (using (s sched :- ascent-scheduler)
    (let ((rows (relational-program-query s.last-result 'invalidate_branch)))
      (let lp ((rs rows :- :list) (acc '() :- :list))
        => :list
        (if (null? rs)
          (reverse acc)
          (let ((row (car rs)))
            (lp (cdr rs)
                (if (and (pair? row) (pair? (cdr row)) (= (cadr row) fact-id))
                  (cons (car row) acc)
                  acc))))))))

;;; Benchmark retained incremental Gerbil-Ascent session over N live cluster ticks.
(def (benchmark-ascent-incremental-ticks (num-ticks : :fixnum := 40) (num-conts : :fixnum := 12))
  => :list
  (let* ((sched (create-ascent-scheduler))
         (t0 (time->seconds (current-time)))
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
    (let* ((elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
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
