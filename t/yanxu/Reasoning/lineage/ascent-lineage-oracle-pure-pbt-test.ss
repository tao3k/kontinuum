;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Algebraic Property-Based Tests for ADR-0177 Stratified Datalog
;;; Federated Lineage-DAG & Ensemble Governance Oracle
;;; (`reasoning/lineage/ascent-lineage-oracle.ss`).

(import :std/test
        :tao3k/kontinuum/reasoning/lineage/ascent-lineage-oracle)

(export ascent-lineage-oracle-pure-pbt-test)

(def (%mk-row g pn ppn (par 100) (dr 0))
  `((generation . ,g)
    (policy_name . ,pn)
    (parent_policy_name . ,ppn)
    (parity_pct . ,par)
    (drift_ppm . ,dr)))

(def ascent-lineage-oracle-pure-pbt-test
  (test-suite "ADR-0177 Ascent Federated Lineage & Governance Oracle Pure PBT"
    (test-case "Lineage DAG accepts clean rooted histories and rejects every defect class"
      (let* ((clean (list (%mk-row 0 "p0" "root")
                          (%mk-row 1 "p1" "p0")
                          (%mk-row 2 "p2" "p1")))
             (r-ok  (ascent-verify-lineage-dag clean 2 rollback-target: 1)))
        (check (cdr (assq 'valid? r-ok)) => #t)
        (check (cdr (assq 'reason r-ok)) => "ok")
        (check (pair? (member 1 (cdr (assq 'rollback-eligible r-ok)))) => #t))
      ;; Self / 2-hop cycle detected
      (let ((r-cyc (ascent-verify-lineage-dag
                     (list (%mk-row 0 "p0" "p1")
                           (%mk-row 1 "p1" "p0"))
                     1)))
        (check (cdr (assq 'valid? r-cyc)) => #f)
        (check (pair? (cdr (assq 'cycles r-cyc))) => #t))
      ;; Unresolved parent rejected (multi-entry verifies deterministic ascending sort in `%sort-ints`)
      (let ((r-unr (ascent-verify-lineage-dag
                     (list (%mk-row 0 "p0" "root")
                           (%mk-row 5 "p5" "ghost-parent")
                           (%mk-row 2 "p2" "ghost-parent")
                           (%mk-row 9 "p9" "ghost-parent")
                           (%mk-row 1 "p1" "ghost-parent"))
                     0)))
        (check (cdr (assq 'valid? r-unr)) => #f)
        (check (cdr (assq 'reason r-unr)) => "ascent-unresolved-parent")
        (check (cdr (assq 'unresolved r-unr)) => '(1 2 5 9)))
      ;; Forward parent inversion rejected
      (let ((r-fwd (ascent-verify-lineage-dag
                     (list (%mk-row 0 "p0" "root")
                           (%mk-row 1 "p1" "p2")
                           (%mk-row 2 "p2" "p0"))
                     2)))
        (check (cdr (assq 'valid? r-fwd)) => #f)
        (check (pair? (cdr (assq 'forward-parents r-fwd))) => #t))
      ;; Duplicate generation rejected
      (let ((r-dup (ascent-verify-lineage-dag
                     (list (%mk-row 0 "p0" "root")
                           (%mk-row 1 "p1a" "p0")
                           (%mk-row 1 "p1b" "p0"))
                     1)))
        (check (cdr (assq 'valid? r-dup)) => #f)
        (check (pair? (cdr (assq 'duplicates r-dup))) => #t))
      ;; Negative generation rejected
      (let ((r-neg (ascent-verify-lineage-dag
                     (list (%mk-row -1 "pneg" "root")
                           (%mk-row 0 "p0" "root"))
                     0)))
        (check (cdr (assq 'valid? r-neg)) => #f)
        (check (pair? (cdr (assq 'negatives r-neg))) => #t))
      ;; Active generation parity/drift breach rejected and rollback target ineligible
      (let ((r-inv (ascent-verify-lineage-dag
                     (list (%mk-row 0 "p0" "root")
                           (%mk-row 1 "p1" "p0" 95 0))
                     1 rollback-target: 1)))
        (check (cdr (assq 'valid? r-inv)) => #f)
        (check (pair? (cdr (assq 'active-invalid r-inv))) => #t)
        (check (pair? (cdr (assq 'rollback-rejected r-inv))) => #t))
      ;; Empty entries & invalid active-gen type fail closed
      (check (cdr (assq 'valid? (ascent-verify-lineage-dag '() 0))) => #f)
      (check (cdr (assq 'valid? (ascent-verify-lineage-dag (list (%mk-row 0 "p0" "root")) "bad"))) => #f))

    (test-case "Ensemble governance enforces sovereignty, 1-hop bridge isolation, and Stage -1 quarantine"
      ;; 1. Same subcluster admitted
      (let ((r-same (ascent-verify-ensemble-governance
                      "cluster-a" "federated" '() "peer-1" "cluster-a")))
        (check (cdr (assq 'admitted? r-same)) => #t)
        (check (cdr (assq 'reason r-same)) => "same-subcluster-admitted"))
      ;; 2. Explicit 1-hop direct bridge admitted when not sovereign
      (let ((r-br (ascent-verify-ensemble-governance
                    "cluster-a" "federated" '("cluster-b") "peer-2" "cluster-b")))
        (check (cdr (assq 'admitted? r-br)) => #t)
        (check (cdr (assq 'reason r-br)) => "explicit-bridge-admitted"))
      ;; 3. Indirect 2-hop transitive relay (A->B, B->C) MUST be denied without direct A->C bridge
      (let ((r-mh (ascent-verify-ensemble-governance
                    "cluster-a" "federated" '("cluster-b") "peer-3" "cluster-c"
                    remote-bridges: '(("cluster-b" . "cluster-c")))))
        (check (cdr (assq 'admitted? r-mh)) => #f)
        (check (cdr (assq 'partition-blocked? r-mh)) => #t)
        (check (cdr (assq 'multi-hop-denied? r-mh)) => #t))
      ;; 4. Sovereign de-federated mode blocks peer imports unless explicitly allowed, and blocks bridges
      (let ((r-sov (ascent-verify-ensemble-governance
                     "cluster-a" "defederated-sovereign" '("cluster-b") "peer-1" "cluster-a"
                     allow-defederated-import?: #f))
            (r-sov-br (ascent-verify-ensemble-governance
                        "cluster-a" "defederated-sovereign" '("cluster-b") "peer-2" "cluster-b"
                        allow-defederated-import?: #t)))
        (check (cdr (assq 'admitted? r-sov)) => #f)
        (check (cdr (assq 'sovereign-blocked? r-sov)) => #t)
        (check (cdr (assq 'admitted? r-sov-br)) => #f)
        (check (cdr (assq 'partition-blocked? r-sov-br)) => #t))
      ;; 5. Outer quarantine AND inner-envelope quarantine anti-smuggling MUST both reject
      (let ((r-oq (ascent-verify-ensemble-governance
                    "cluster-a" "federated" '() "peer-byz" "cluster-a"
                    quarantined-peers: '("peer-byz")))
            (r-iq (ascent-verify-ensemble-governance
                    "cluster-a" "federated" '() "peer-clean" "cluster-a"
                    quarantined-peers: '("peer-byz")
                    envelope-peer-ids: '("peer-clean" "peer-byz"))))
        (check (cdr (assq 'admitted? r-oq)) => #f)
        (check (cdr (assq 'outer-quarantine-blocked? r-oq)) => #t)
        (check (cdr (assq 'admitted? r-iq)) => #f)
        (check (cdr (assq 'inner-quarantine-blocked? r-iq)) => #t)
        (check (pair? (member "peer-byz" (cdr (assq 'blocked-inner-peers r-iq)))) => #t))
      ;; 6. Invalid empty string inputs fail closed
      (let ((r-bad (ascent-verify-ensemble-governance "" "federated" '() "p" "c")))
        (check (cdr (assq 'admitted? r-bad)) => #f)
        (check (cdr (assq 'reason r-bad)) => "ascent-invalid-governance-input")))))
