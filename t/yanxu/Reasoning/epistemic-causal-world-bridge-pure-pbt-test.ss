;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for Constitutional Law 9 (`Theorem LM-4`):
;;;   `reasoning/temporal-causality/epistemic-causal-world-projection.ss`

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-world-projection)

(export epistemic-causal-world-bridge-pure-pbt-test)

(def (%mk-node id pid mode auth branch vt0 vt1 facts)
  (make-epistemic-org-node
    id pid "sub-bridge" 1 1 id '() '() '() '() '() #t
    mode branch vt0 vt1 1 auth "tenant-b" 100 50 25 facts))

(def (%mk-graph nodes edges)
  (let ((ht (make-hash-table)))
    (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) nodes)
    (make-epistemic-org-graph nodes edges ht)))

(def (%mk-plan super32-ids excised-ids)
  (make-epistemic-surgical-bridge-plan
    #t 'ok '() super32-ids '() '() '() excised-ids super32-ids '() #t #t 250 100 0))

(def (%sexpr-contains? expr target)
  (cond
    ((equal? expr target) #t)
    ((pair? expr) (or (%sexpr-contains? (car expr) target)
                      (%sexpr-contains? (cdr expr) target)))
    (else #f)))

(def epistemic-causal-world-bridge-pure-pbt-test
  (test-suite "epistemic-causal-world-bridge-pure-pbt-test"
    (test-case "epistemic-authority-rank->symbol maps all four authority tiers accurately"
      (check (epistemic-authority-rank->symbol +AUTHORITY-SYSTEM-TELEMETRY+) => 'system-telemetry)
      (check (epistemic-authority-rank->symbol 99) => 'system-telemetry)
      (check (epistemic-authority-rank->symbol +AUTHORITY-SIGNED-POLICY+) => 'signed-policy)
      (check (epistemic-authority-rank->symbol +AUTHORITY-DISTILLED-RULE+) => 'distilled-rule)
      (check (epistemic-authority-rank->symbol 0) => 'nl-lifter-hypothesis))

    (test-case "epistemic-project-bridge-into-causal-world! enforces authority dominance, retraction, and feedback"
      (let* ((w   (create-causal-world '(rpo-zero)))
             ;; Seed committed telemetry fact (rank 3) and a retracted fact to be excised
             (_   (causal-world-assert-fact! w 'db 'mode 'primary 0 100 'system-telemetry 'seed-tel))
             (_   (causal-world-assert-fact! w 'cache 'state 'stale 0 100 'signed-policy 'n-old))
             (n-old (%mk-node "n-old" #f +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+
                              +AUTHORITY-SIGNED-POLICY+ 0 0 100 '((cache state stale))))
             (n-whatif (%mk-node "n-whatif" "n-old" +EPISTEMIC-MODE-EPHEMERAL-WHATIF+
                                 0 7 0 100 '((db mode shadow))))
             ;; Rank-0 hypothesis trying to override rank-3 db/mode=primary -> MUST BE REJECTED!
             (n-low (%mk-node "n-low" #f +EPISTEMIC-MODE-COMMITTED+
                              0 0 0 100 '((db mode hacked) (bad-short))))
             ;; Rank-3 telemetry asserting a fresh fact + overriding cache/state -> MUST BE ADMITTED!
             (n-hi  (%mk-node "n-hi" #f +EPISTEMIC-MODE-COMMITTED+
                              +AUTHORITY-SYSTEM-TELEMETRY+ 0 0 100 '((cache state fresh) (svc health ok))))
             (edges (list
                      (make-epistemic-lateral-edge "n-hi" "n-low" 'contradicts +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1)
                      (make-epistemic-lateral-edge "n-hi" "n-old" 'supersedes +EPISTEMIC-MODE-COMMITTED+ 0 0 100 1)))
             (g     (%mk-graph (list n-old n-whatif n-low n-hi) edges))
             (ctx   (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-b" 3))
             (plan  (%mk-plan '("n-low" "n-hi" "n-whatif") '("n-old" "n-whatif")))
             (rcpt  (epistemic-project-bridge-into-causal-world!
                      w g plan ctx retract-excised?: #t)))
        (check (epistemic-causal-projection-receipt-facts-admitted rcpt) => 2)
        (check (epistemic-causal-projection-receipt-facts-rejected-authority rcpt) => 1)
        ;; Only n-old (RETRACTED_SUPERSEDED) is retracted; n-whatif (EPHEMERAL_WHATIF) is NOT retracted
        (check (epistemic-causal-projection-receipt-retracted-excised rcpt) => 1)
        (check (epistemic-causal-projection-receipt-contradiction-pairs rcpt) => '(("n-hi" . "n-low")))
        (check (epistemic-causal-projection-receipt-supersession-pairs rcpt) => '(("n-hi" . "n-old")))
        (let ((ref (epistemic-causal-projection-receipt-next-refined-sexpr rcpt)))
          (check (pair? ref) => #t)
          (check (%sexpr-contains? ref "n-hi") => #t)
          (check (%sexpr-contains? ref "n-low") => #t))
        ;; Verify db/mode stayed 'primary (rank-0 override blocked!) and svc/health became 'ok
        (let-values (((db-val db-auth) (causal-world-query-fact-with-authority w 'db 'mode 10))
                     ((sv-val _sv-a)   (causal-world-query-fact-with-authority w 'svc 'health 10)))
          (check db-val => 'primary)
          (check db-auth => +AUTHORITY-SYSTEM-TELEMETRY+)
          (check sv-val => 'ok))
        ;; Clean world with no edges/open assumptions returns #f for next-refined-sexpr
        (let* ((w2    (create-causal-world '()))
               (g2    (%mk-graph (list n-hi) '()))
               (plan2 (%mk-plan '("n-hi") '()))
               (rcpt2 (epistemic-project-bridge-into-causal-world! w2 g2 plan2 ctx)))
          (check (epistemic-causal-projection-receipt-facts-admitted rcpt2) => 2)
          (check (epistemic-causal-projection-receipt-retracted-excised rcpt2) => 0)
          (check (epistemic-causal-projection-receipt-next-refined-sexpr rcpt2) => #f))))

    (test-case "epistemic-bridge->belief-branch materializes only ephemeral what-if facts"
      (let* ((n-com  (%mk-node "n-com" #f +EPISTEMIC-MODE-COMMITTED+
                               +AUTHORITY-SIGNED-POLICY+ 0 0 100 '((a b c))))
             (n-wif  (%mk-node "n-wif" "n-com" +EPISTEMIC-MODE-EPHEMERAL-WHATIF+
                               0 5 10 80 '((replica mode lagging) (short-only))))
             (g      (%mk-graph (list n-com n-wif) '()))
             (ctx    (make-epistemic-mvcc-query-ctx 20 10 5 "tenant-b" 2))
             (plan   (%mk-plan '("n-com" "n-wif") '()))
             (bb     (epistemic-bridge->belief-branch 'shadow-5 0.35 g plan ctx resources: '((gpu . 1)))))
        (check (belief-branch-id bb) => 'shadow-5)
        (check (belief-branch-prob bb) => 0.35)
        (check (belief-branch-facts bb) => '((replica mode lagging 10 80)))
        (check (belief-branch-resources bb) => '((gpu . 1)))))

    (test-case "epistemic-adapt-sexpr-from-causal-feedback matches UNSAT core nodes case-insensitively"
      (let* ((n-a  (%mk-node "Node-Alpha" #f +EPISTEMIC-MODE-COMMITTED+
                             +AUTHORITY-SIGNED-POLICY+ 0 0 100 '()))
             (n-b  (%mk-node "Node-Beta" #f +EPISTEMIC-MODE-COMMITTED+
                             +AUTHORITY-SIGNED-POLICY+ 0 0 100 '()))
             (g    (%mk-graph (list n-a n-b) '()))
             (ctx  (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-b" 3))
             (dag  (make-causal-dag-plan
                     'unsat 1 10 '() '() '()
                     '((cutover "short" "missing premise on node-alpha precondition"))))
             ;; Pure UNSAT match only (empty high-surprisal/contradiction seeds) so %str-ci-contains? is exact
             (e1   (epistemic-adapt-sexpr-from-causal-feedback
                     '(any) g ctx
                     dag-plan-opt: dag
                     extra-hops: 3))
             (e2   (epistemic-adapt-sexpr-from-causal-feedback '(any) g ctx)))
        (check (pair? e1) => #t)
        (check (%sexpr-contains? e1 "Node-Alpha") => #t)
        (check (%sexpr-contains? e1 "Node-Beta") => #f)
        (check (pair? e2) => #t)
        (check (%sexpr-contains? e2 "Node-Alpha") => #f)))))
