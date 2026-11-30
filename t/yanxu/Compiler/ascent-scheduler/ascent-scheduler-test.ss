;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        (only-in :tao3k/kontinuum/runtime/inference-engine/objects
                 agent-lifecycle-report-offload-decisions
                 agent-lifecycle-report-hbm-after-offload
                 agent-lifecycle-report-prefetch-decisions
                 agent-lifecycle-report-hbm-after-prefetch
                 agent-lifecycle-report-recomputed-tokens))
(export ascent-scheduler-test)

(def ascent-scheduler-test
  (test-suite "Compiler.ascent-scheduler"
    (test-case "Gerbil-Ascent incremental scheduler drives offload and predictive prefetch"
      (let* ((state-mod (.get Runtime recurrent-state))
             (sched-mod (.get Compiler ascent-scheduler))
             (engine-mod (.get Runtime inference-engine))
             (pool ((.get state-mod create-kv-pool) 16))
             (agents '((1 ("t1" "t2" "t3") "slow-tool" 2000 ("done1"))
                       (2 ("t4" "t5")      "fast-tool"   50 ("done2"))))
             (rep ((.get engine-mod run-agent-suspend-lifecycle) pool agents)))
        (check (procedure? (.get sched-mod create-ascent-scheduler)) => #t)
        (check (agent-lifecycle-report-offload-decisions rep) => 3)
        (check (agent-lifecycle-report-hbm-after-offload rep) => 2)
        (check (agent-lifecycle-report-prefetch-decisions rep) => 3)
        (check (agent-lifecycle-report-hbm-after-prefetch rep) => 5)
        (check (agent-lifecycle-report-recomputed-tokens rep) => 0)))

    (test-case "Multi-node prefix-affine routing, overload spillover, and 40-tick incremental benchmark"
      (let* ((sched-mod (.get Compiler ascent-scheduler))
             (bench ((.get sched-mod benchmark-ascent-incremental-ticks) 40 12)))
        (check (cdr (assq 'ticks bench)) => 40)
        (check (> (cdr (assq 'affine-routes bench)) 0) => #t)
        (check (> (cdr (assq 'spillover-migrations bench)) 0) => #t)
        (check (> (cdr (assq 'offloads bench)) 0) => #t)
        (check (> (cdr (assq 'prefetches bench)) 0) => #t)
        (check (> (cdr (assq 'reclaims bench)) 0) => #t)))

    (test-case "Selective mid-flight fact invalidation isolates affected branches from unrelated branches"
      (let* ((sched-mod (.get Compiler ascent-scheduler))
             (sched ((.get sched-mod create-ascent-scheduler))))
        ;; Branches 1 & 2 depend on Fact 1001; Branch 3 depends on Fact 7842.
        ((.get sched-mod scheduler-update!)
         sched
         '((cont_status . ((1 0) (2 0) (3 0)))
           (branch_fact_dep . ((1 1001) (2 1001) (3 7842)))
           (fact_invalidated . ((1001)))))
        (let ((affected ((.get sched-mod scheduler-query-invalidated) sched 1001))
              (unaffected ((.get sched-mod scheduler-query-invalidated) sched 7842)))
          (check (and (member 1 affected) (member 2 affected) (not (member 3 affected)) #t) => #t)
          (check (length affected) => 2)
          (check unaffected => '()))))

    (test-case "Phase G relational wave formation: transitive DAG blocking, lineage clustering, and SLA-guarded spec eligibility"
      (let* ((sched-mod (.get Compiler ascent-scheduler))
             (sched ((.get sched-mod create-ascent-scheduler))))
        ;; 6 continuations:
        ;;   1, 2: ready, share spine 900, high overlap, relaxed SLA (500ms) -> admissible + lineage + spec_eligible
        ;;   3: ready, shares spine 900, zero overlap, relaxed SLA -> admissible + lineage, NOT spec_eligible
        ;;   4: ready, shares spine 901, high overlap, TIGHT SLA (80ms) -> admissible + sla_urgent, NOT spec_eligible
        ;;   5: ready, waits_on 6 (suspended) -> dep_blocked, NOT admissible
        ;;   7: ready, waits_on 5 -> transitively dep_blocked, NOT admissible
        ((.get sched-mod scheduler-update!)
         sched
         '((cont_status . ((1 0) (2 0) (3 0) (4 0) (5 0) (6 1) (7 0)))
           (cont_waits_on . ((5 6) (7 5)))
           (cont_sla_slack . ((1 500) (2 500) (3 500) (4 80) (5 500) (7 500)))
           (cont_overlap . ((1 1) (2 1) (3 0) (4 1) (5 1) (7 1)))
           (cont_lineage . ((1 900) (2 900) (3 900) (4 901) (5 900) (7 900)))))
        (let* ((wf ((.get sched-mod scheduler-query-wave-formation) sched))
               (adm (map car (cdr (assq 'admissible wf))))
               (blk (map car (cdr (assq 'dep-blocked wf))))
               (urg (map car (cdr (assq 'sla-urgent wf))))
               (lin (cdr (assq 'lineage-members wf)))
               (spc (map car (cdr (assq 'spec-eligible wf)))))
          (check (length adm) => 4)
          (check (and (member 1 adm) (member 2 adm) (member 3 adm) (member 4 adm) #t) => #t)
          (check (and (member 5 blk) (member 7 blk) (= (length blk) 2)) => #t)
          (check urg => '(4))
          (check (length lin) => 3)
          (check (and (member 1 spc) (member 2 spc) (= (length spc) 2)) => #t))))))
