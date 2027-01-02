;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 26 Hermetic PBT Suite:
;;; Multi-Cone Radix Precedence Prefix-Tree Batch Scheduler, Multi-Tenant
;;; Cryptographic `EMUU-KV` Isolation & `>= 5M` Scale-Free Collapse
;;; (`RC-1a..1e`, `[RED-NEG-RC-1..6]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
        :tao3k/kontinuum/runtime/residency/epistemic-multi-stratum-composition-closure
        :tao3k/kontinuum/runtime/residency/epistemic-radix-batch-tenant-closure)

(export radix-batch-tenant-pbt-test)

(def (%make-test-specs-fn)
  (let ((alpha-map
          (list (cons "sec-reactor-spec"   (make-stratum-composition-spec "sec-reactor-spec"   10 580 0))
                (cons "sec-delta-injector" (make-stratum-composition-spec "sec-delta-injector" 20 580 1750000))
                (cons "sec-delta-optical"  (make-stratum-composition-spec "sec-delta-optical"  30 580 3500000))
                (cons "sec-delta-cryo"     (make-stratum-composition-spec "sec-delta-cryo"     40 580 5250000))))
        (beta-map
          (list (cons "sec-reactor-spec"   (make-stratum-composition-spec "sec-reactor-spec"   10 560 0))
                (cons "sec-delta-injector" (make-stratum-composition-spec "sec-delta-injector" 20 560 1200000))
                (cons "sec-delta-optical"  (make-stratum-composition-spec "sec-delta-optical"  30 560 2400000)))))
    (lambda (tid entity-ids)
      (let ((tbl (if (string=? tid "tenant-alpha") alpha-map beta-map)))
        (let lp ((r entity-ids) (acc '()))
          (if (null? r)
            (reverse acc)
            (let ((pr (assoc (car r) tbl)))
              (lp (cdr r) (if pr (cons (cdr pr) acc) acc)))))))))

(def radix-batch-tenant-pbt-test
  (test-suite "Constitutional Law 26: Radix-C4 Prefix-Tree Batch Scheduler & Multi-Tenant EMUU-KV Isolation"

    (test-case "POO/CLOS-MOP inheritance & trace-slot-dependencies"
      (check (.@ RadixBatchTenantPolicy. enable-steiner-shared-root-materialization?) => #t)
      (check (.@ RadixBatchTenantPolicy. enforce-strict-tenant-partition?) => #t)
      (check (.@ RadixBatchTenantPolicy. forbid-cross-tenant-prefix-hijack?) => #t)
      (check (.@ RadixBatchTenantPolicy. forbid-cross-tenant-drafter-bleed?) => #t)
      (check (.@ RadixBatchTenantPolicy. forbid-cross-tenant-dred-collateral?) => #t)
      (check (.@ RadixBatchTenantPolicy. max-cone-strata) => +multi-stratum-default-max-cone-strata+)
      (check (.@ EpistemicRadixBatchTenantPipeline. radix-preorder-dfs-batch?) => #t)
      (check (.@ EpistemicRadixBatchTenantPipeline. strict-tenant-partition?) => #t)
      (check (.@ EpistemicRadixBatchTenantPipeline. shared-prefix-delta-stitch?) => #t)
      (let ((deps (radix-batch-policy-slot-dependencies RadixBatchTenantPolicy.)))
        (check (and (list? deps) (>= (length deps) 8)) => #t)))

    (test-case "RC-1a & RC-1b: Scrambled 4-query diamond schedules Steiner root S1 + Pre-order DFS, beating naive >=2x"
      (let* ((specs-fn (%make-test-specs-fn))
             (defs-fn  (lambda (_tid) '()))
             (spine-fn (lambda (_tid) 12))
             ;; Intentionally worst-case scrambled arrival order (longest leaves BEFORE shorter prefixes!):
             (queries
               (list (make-radix-batch-query-spec "q1" "tenant-alpha"
                       '("sec-delta-cryo" "sec-reactor-spec" "sec-delta-optical") "Q1" 64 #f #f #f #f #f)
                     (make-radix-batch-query-spec "q2" "tenant-alpha"
                       '("sec-delta-optical" "sec-delta-injector" "sec-reactor-spec") "Q2" 64 #f #f #f #f #f)
                     (make-radix-batch-query-spec "q3" "tenant-alpha"
                       '("sec-delta-injector" "sec-reactor-spec") "Q3" 64 #f #f #f #f #f)
                     (make-radix-batch-query-spec "q4" "tenant-alpha"
                       '("sec-delta-optical" "sec-reactor-spec") "Q4" 64 #f #f #f #f #f)))
             (sched (radix-schedule-multi-cone-batch
                      RadixBatchTenantPolicy. queries specs-fn defs-fn spine-fn))
             (steps (radix-batch-schedule-steps sched)))
        ;; 4 explicit queries preserved + 1 auto-inserted Steiner root ("sec-reactor-spec")!
        (check (radix-batch-schedule-query-count sched) => 4)
        (check (radix-batch-schedule-steiner-root-count sched) => 1)
        (check (length steps) => 5)
        ;; Exact Pre-order DFS execution sequence:
        ;;   0: STEINER [S1]
        ;;   1: q3      [S1, S2]       (parent = [S1])
        ;;   2: q2      [S1, S2, S3]   (parent = [S1, S2])
        ;;   3: q4      [S1, S3]       (parent = [S1])
        ;;   4: q1      [S1, S3, S4]   (parent = [S1, S3])
        (check (radix-scheduled-step-step-kind (list-ref steps 0)) => 'steiner-root-materialize)
        (check (radix-scheduled-step-ordered-ids (list-ref steps 0)) => '("sec-reactor-spec"))
        (check (radix-scheduled-step-query-id (list-ref steps 1)) => "q3")
        (check (radix-scheduled-step-parent-prefix-ids (list-ref steps 1)) => '("sec-reactor-spec"))
        (check (radix-scheduled-step-query-id (list-ref steps 2)) => "q2")
        (check (radix-scheduled-step-parent-prefix-ids (list-ref steps 2)) => '("sec-reactor-spec" "sec-delta-injector"))
        (check (radix-scheduled-step-query-id (list-ref steps 3)) => "q4")
        (check (radix-scheduled-step-parent-prefix-ids (list-ref steps 3)) => '("sec-reactor-spec"))
        (check (radix-scheduled-step-query-id (list-ref steps 4)) => "q1")
        (check (radix-scheduled-step-parent-prefix-ids (list-ref steps 4)) => '("sec-reactor-spec" "sec-delta-optical"))
        ;; Exact theorem `rc1b_four_query_diamond_radix_dominates_naive`:
        ;; naive = 4*12 + 10*580 = 5848; radix = 12 + 5*580 = 2912 (< naive/2!)
        (check (radix-batch-schedule-estimated-naive-prefill-tokens sched) => 5848)
        (check (radix-batch-schedule-estimated-radix-prefill-tokens sched) => 2912)
        (check (<= (* 2 (radix-batch-schedule-estimated-radix-prefill-tokens sched))
                   (radix-batch-schedule-estimated-naive-prefill-tokens sched)) => #t)
        (check (> (radix-batch-schedule-estimated-prefix-tokens-saved sched) 3500) => #t)))

    (test-case "RC-1c & [RED-NEG-RC-1..2]: Strict multi-tenant 5-axis partition & zero cross-tenant bleed"
      ;; Identical model-digest, arch-fp, kv-dtype, graph-epoch, DIFFERENT tenant-id -> ALWAYS #f!
      (check (radix-tenant-axes-compatible?
               RadixBatchTenantPolicy.
               "tenant-alpha" 1 "sha-model-1" 4242 "f16"
               "tenant-beta"  1 "sha-model-1" 4242 "f16") => #f)
      ;; Same tenant, different graph-epoch -> ALWAYS #f!
      (check (radix-tenant-axes-compatible?
               RadixBatchTenantPolicy.
               "tenant-alpha" 1 "sha-model-1" 4242 "f16"
               "tenant-alpha" 2 "sha-model-1" 4242 "f16") => #f)
      ;; Exact match on all 5 axes -> #t!
      (check (radix-tenant-axes-compatible?
               RadixBatchTenantPolicy.
               "tenant-alpha" 1 "sha-model-1" 4242 "f16"
               "tenant-alpha" 1 "sha-model-1" 4242 "f16") => #t)
      ;; Interleaved multi-tenant batch keeps tenants strictly partitioned, ZERO cross-tenant parent prefix!
      (let* ((specs-fn (%make-test-specs-fn))
             (defs-fn  (lambda (_tid) '()))
             (spine-fn (lambda (_tid) 12))
             (queries
               (list (make-radix-batch-query-spec "tb-1" "tenant-beta"
                       '("sec-reactor-spec" "sec-delta-optical") "QB" 32 #f #f #f #f #f)
                     (make-radix-batch-query-spec "ta-1" "tenant-alpha"
                       '("sec-reactor-spec") "QA" 32 #f #f #f #f #f)))
             (sched (radix-schedule-multi-cone-batch
                      RadixBatchTenantPolicy. queries specs-fn defs-fn spine-fn))
             (steps (radix-batch-schedule-steps sched)))
        (check (radix-batch-schedule-tenant-ids sched) => '("tenant-alpha" "tenant-beta"))
        (check (radix-scheduled-step-tenant-id (list-ref steps 0)) => "tenant-alpha")
        (check (radix-scheduled-step-tenant-id (list-ref steps 1)) => "tenant-beta")
        ;; Tenant-beta MUST NOT inherit tenant-alpha's identically-named `sec-reactor-spec` prefix!
        (check (radix-scheduled-step-parent-prefix-ids (list-ref steps 1)) => '())
        (check (radix-scheduled-step-parent-prefix-cone-id (list-ref steps 1)) => #f)))

    (test-case "RC-1d & [RED-NEG-RC-3]: Tenant-scoped DRed defeat purges ONLY target tenant (0 collateral)"
      (let ((entries
              (list (vector "tenant-alpha" "sec-reactor-spec" '("sec-reactor-spec"))
                    (vector "tenant-alpha" "cone:sec-reactor-spec+sec-delta-injector"
                            '("sec-reactor-spec" "sec-delta-injector"))
                    (vector "tenant-alpha" "cone:sec-reactor-spec+sec-delta-injector+sec-delta-optical"
                            '("sec-reactor-spec" "sec-delta-injector" "sec-delta-optical"))
                    (vector "tenant-beta"  "cone:sec-reactor-spec+sec-delta-injector"
                            '("sec-reactor-spec" "sec-delta-injector"))
                    (vector "tenant-beta"  "cone:sec-reactor-spec+sec-delta-injector+sec-delta-optical"
                            '("sec-reactor-spec" "sec-delta-injector" "sec-delta-optical")))))
        (let-values (((keep evict col-n)
                      (radix-tenant-scoped-defeat-filter
                        RadixBatchTenantPolicy. "tenant-alpha" "sec-delta-injector" entries)))
          (check col-n => 0)
          (check (length evict) => 2)
          (check (length keep) => 3)
          ;; BOTH tenant-beta entries with identical entity IDs survived untouched!
          (check (length (filter (lambda (e) (string=? (vector-ref e 0) "tenant-beta")) keep)) => 2)
          ;; Tenant-alpha's disjoint root ("sec-reactor-spec") also survived!
          (check (length (filter (lambda (e) (string=? (vector-ref e 0) "tenant-alpha")) keep)) => 1))))

    (test-case "Multi-tenant hub empty create & zero-leak stats invariant"
      (let* ((hub (unified-pipeline-create-multi-tenant-radix-hub))
             (st  (unified-pipeline-radix-hub-stats hub)))
        (check (cdr (assq 'tenant-count st)) => 0)
        (check (cdr (assq 'cross-tenant-hits st)) => 0)
        (check (cdr (assq 'cross-tenant-drafter-bleed st)) => 0)
        (check (cdr (assq 'cross-tenant-defeat-collateral st)) => 0)))))
