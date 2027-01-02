;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Oracle for `epistemic-radix-batch-tenant-policy.ss`
;;; (Constitutional Law 26 — Radix-C4 Prefix-Tree Batch & Multi-Tenant Isolation).

(import :std/test
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy)

(export epistemic-radix-batch-tenant-policy-pure-pbt-test)

(.def (NoSteinerRadixPolicy. @ RadixBatchTenantPolicy.)
  enable-steiner-shared-root-materialization?: #f)

(def epistemic-radix-batch-tenant-policy-pure-pbt-test
  (test-suite "epistemic-radix-batch-tenant-policy-pure-pbt"

    (test-case "tenant-5axis-compatibility-and-prefix-predicates"
      ;; Strict 5-axis compatibility
      (check (radix-tenant-axes-compatible?
               RadixBatchTenantPolicy. "t-a" 5 "md-1" 101 "f16" "t-a" 5 "md-1" 101 "f16")
             => #t)
      (check (radix-tenant-axes-compatible?
               RadixBatchTenantPolicy. "t-a" 5 "md-1" 101 "f16" "t-b" 5 "md-1" 101 "f16")
             => #f)
      (check (radix-tenant-axes-compatible?
               RadixBatchTenantPolicy. "t-a" 5 "md-1" 101 "f16" "t-a" 6 "md-1" 101 "f16")
             => #f)
      (check (radix-tenant-axes-compatible?
               RadixBatchTenantPolicy. "t-a" 5 "md-1" 101 "f16" "t-a" 5 "md-2" 101 "f16")
             => #f)
      (check (radix-tenant-axes-compatible?
               RadixBatchTenantPolicy. "t-a" 5 "md-1" 101 "f16" "t-a" 5 "md-1" 202 "f16")
             => #f)
      (check (radix-tenant-axes-compatible?
               RadixBatchTenantPolicy. "t-a" 5 "md-1" 101 "f16" "t-a" 5 "md-1" 101 "bf16")
             => #f)
      ;; Ordered prefix predicate
      (check (radix-ids-prefix-of? RadixBatchTenantPolicy. '() '("a" "b")) => #t)
      (check (radix-ids-prefix-of? RadixBatchTenantPolicy. '("a") '("a" "b")) => #t)
      (check (radix-ids-prefix-of? RadixBatchTenantPolicy. '("a" "b") '("a" "b")) => #t)
      (check (radix-ids-prefix-of? RadixBatchTenantPolicy. '("a" "b" "c") '("a" "b")) => #f)
      (check (radix-ids-prefix-of? RadixBatchTenantPolicy. '("a" "x") '("a" "b")) => #f))

    (test-case "steiner-prefix-extraction-shortest-first-and-dedup"
      ;; Two sibling 3-stratum cones sharing ("a") and ("a" "b"), plus duplicate and explicit root
      (let ((pfxs (radix-extract-steiner-prefixes
                    RadixBatchTenantPolicy.
                    '(("a" "b" "c")
                      ("a" "b" "d")
                      ("a" "b" "d")
                      ("a" "e")))))
        ;; ("a") has 3 descendants, ("a" "b") has 2 descendants; shortest-first!
        (check pfxs => '(("a") ("a" "b"))))
      ;; Already-explicit prefix ("a") must NOT be duplicated as Steiner root
      (let ((pfxs (radix-extract-steiner-prefixes
                    RadixBatchTenantPolicy.
                    '(("a") ("a" "b" "c") ("a" "b" "d")))))
        (check pfxs => '(("a" "b"))))
      ;; Degree-1 prefix produces no Steiner root
      (check (radix-extract-steiner-prefixes RadixBatchTenantPolicy. '(("x" "y") ("p" "q")))
             => '()))

    (test-case "multi-cone-radix-batch-dominates-naive-and-isolates-tenants"
      (let* ((mk-spec (lambda (id rank tok) (make-stratum-composition-spec id rank tok 0)))
             (catalog (hash ("s0" (mk-spec "s0" 0 100))
                            ("s1" (mk-spec "s1" 1 80))
                            ("s2" (mk-spec "s2" 2 40))
                            ("s3" (mk-spec "s3" 2 50))
                            ("s4" (mk-spec "s4" 3 30))
                            ("sdef" (mk-spec "sdef" 4 20))))
             (specs-fn (lambda (_tid ids) (map (lambda (id) (hash-ref catalog id)) ids)))
             (defs-fn  (lambda (tid) (if (string=? tid "tenant-a") '("sdef") '())))
             (spine-fn (lambda (_tid) 64)))
        ;; Fast-fail explicit 2-step prefix-reuse & distinct-rank ordering check (no length-1 Steiner root)
        (let* ((p-root (make-radix-batch-query-spec "qp0" "tenant-a" '("s0" "s1") "root" 16 #f #f #f #f #f))
               (p-hi   (make-radix-batch-query-spec "qp-hi" "tenant-a" '("s0" "s1" "s4") "hi" 16 #f #f #f #f #f))
               (p-lo   (make-radix-batch-query-spec "qp-lo" "tenant-a" '("s0" "s1" "s2") "lo" 16 #f #f #f #f #f))
               (psched (radix-schedule-multi-cone-batch
                         NoSteinerRadixPolicy. (list p-hi p-root p-lo) specs-fn defs-fn spine-fn))
               (psteps (radix-batch-schedule-steps psched)))
          (check (map radix-scheduled-step-query-id psteps) => '("qp0" "qp-lo" "qp-hi"))
          (check (radix-scheduled-step-parent-prefix-cone-id (cadr psteps)) => "cone:s0+s1")
          (check (fx> (radix-batch-schedule-estimated-prefix-tokens-saved psched) 0) => #t))
        (let* ((q1 (make-radix-batch-query-spec "q-a2" "tenant-a" '("s2" "s0" "s1") "ask2" 32 #f #f #f #f #f))
               (q2 (make-radix-batch-query-spec "q-b1" "tenant-b" '("s0" "s1" "s2") "askb" 32 #f #f #f #f #f))
               (q3 (make-radix-batch-query-spec "q-a1" "tenant-a" '("s3" "s1" "s0") "ask1" 32 #f #f #f #f #f))
               (q4 (make-radix-batch-query-spec "q-a3" "tenant-a" '("s0" "s1" "sdef") "ask3" 32 #f #f #f #f #f))
               (q5 (make-radix-batch-query-spec "q-a0" "tenant-a" '("s0" "s1" "s2") "ask0" 32 #f #f #f #f #f))
               (q6 (make-radix-batch-query-spec "q-bad" "tenant-b" '("s0" "s1") "hijack" 16 #f #f #f #t #f))
               (q7 (make-radix-batch-query-spec "q-strict" "tenant-a" '("s0" "sdef") "strict" 16 #f #f #t #f #f))
               (sched (radix-schedule-multi-cone-batch
                        RadixBatchTenantPolicy.
                        (list q1 q2 q3 q4 q5 q6 q7)
                        specs-fn defs-fn spine-fn))
               (steps (radix-batch-schedule-steps sched)))
          (check (radix-batch-schedule-query-count sched) => 7)
          (check (radix-batch-schedule-tenant-ids sched) => '("tenant-a" "tenant-b"))
          ;; ("s0") is Steiner root for tenant-a (descendants ("s0" "s1"), ("s0" "s1" "s2"), ("s0" "s1" "s3"), ("s0" "sdef"))
          (check (fx>= (radix-batch-schedule-steiner-root-count sched) 1) => #t)
          ;; Total steps = queries + steiner roots (zero dropped queries!)
          (check (length steps) => (fx+ 7 (radix-batch-schedule-steiner-root-count sched)))
          ;; Strict cost domination: Radix + Steiner prefill < Naive arrival prefill!
          (check (fx< (radix-batch-schedule-estimated-radix-prefill-tokens sched)
                      (radix-batch-schedule-estimated-naive-prefill-tokens sched))
                 => #t)
          (check (fx> (radix-batch-schedule-estimated-prefix-tokens-saved sched) 0) => #t)
          ;; First step must be tenant-a Steiner root ("s0")
          (check (radix-scheduled-step-step-kind (car steps)) => 'steiner-root-materialize)
          (check (radix-scheduled-step-tenant-id (car steps)) => "tenant-a")
          (check (radix-scheduled-step-ordered-ids (car steps)) => '("s0"))
          ;; Tie-break on identical path ("s0" "s1" "s2"): q-a0 strictly before q-a2
          (let ((a-ids (map radix-scheduled-step-query-id
                            (filter (lambda (st)
                                      (and (string=? (radix-scheduled-step-tenant-id st) "tenant-a")
                                           (equal? (radix-scheduled-step-ordered-ids st) '("s0" "s1" "s2"))))
                                    steps))))
            (check a-ids => '("q-a0" "q-a2")))
          ;; Tenant-b first non-bad query MUST have no cross-tenant parent prefix (#f)!
          (let ((b-ok (car (filter (lambda (st)
                                     (and (string=? (radix-scheduled-step-tenant-id st) "tenant-b")
                                          (string=? (radix-scheduled-step-query-id st) "q-b1")))
                                   steps))))
            (check (radix-scheduled-step-parent-prefix-cone-id b-ok) => #f)))))

    (test-case "tenant-scoped-dred-defeat-zero-collateral-and-slot-deps"
      (let ((entries (list (vector "tenant-a" "cone:s0+s1" '("s0" "s1"))
                           (vector "tenant-a" "cone:s0+s2" '("s0" "s2"))
                           (vector "tenant-b" "cone:s0+s1" '("s0" "s1")))))
        (let-values (((keep evict collateral)
                      (radix-tenant-scoped-defeat-filter
                        RadixBatchTenantPolicy. "tenant-a" "s1" entries)))
          (check collateral => 0)
          (check (length evict) => 1)
          (check (vector-ref (car evict) 0) => "tenant-a")
          (check (vector-ref (car evict) 1) => "cone:s0+s1")
          (check (length keep) => 2)
          ;; tenant-b's identically named cone survives 100% untouched!
          (check (vector-ref (cadr keep) 0) => "tenant-b")))
      (let ((deps (radix-batch-policy-slot-dependencies RadixBatchTenantPolicy.)))
        (check (pair? deps) => #t)
        (check (fx>= (length deps) 8) => #t)))))
