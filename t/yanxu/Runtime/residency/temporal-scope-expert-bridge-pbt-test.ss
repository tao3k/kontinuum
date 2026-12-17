;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Integration & Property-Based Tests (PBT #55) for the Multi-Plane
;;; Epistemic Temporal-Scope Expert Bridge (`Org × ISO GQL × Lineage × DRed ×
;;; :gerbil-ascent` -> Percentage-Bounded POO Expert Residency Quotas)
;;; (`t/yanxu/Runtime/residency/temporal-scope-expert-bridge-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/std/lease/online-expert-residency-convergence
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/decode/expert-trigger
        :tao3k/kontinuum/runtime/residency/epistemic-temporal-scope-expert-bridge)

(export temporal-scope-expert-bridge-pbt-test)

(def +ORG-MULTI-SCOPE+
  (string-append
    "* TODO [#A] Scope Alpha Primary :physics:telemetry:\n"
    "DEADLINE: <2026-12-17 Thu 20:00> SCHEDULED: <2026-12-17 Thu 08:00>\n"
    ":PROPERTIES:\n"
    ":ID: sc-alpha\n"
    ":TENANT_DOMAIN: lab-a\n"
    ":END:\n"
    "Primary high-authority active scope.\n\n"
    "* TODO [#C] Scope Beta Concurrent :systems:audit:\n"
    "DEADLINE: <2026-12-17 Thu 12:00> SCHEDULED: <2026-12-17 Thu 08:00>\n"
    ":PROPERTIES:\n"
    ":ID: sc-beta\n"
    ":SUPPORTS: sc-alpha\n"
    ":TENANT_DOMAIN: lab-a\n"
    ":END:\n"
    "Lower-authority concurrent scope with 12:00 deadline.\n\n"
    "* TODO [#B] Scope Gamma Scheduled :quant:risk:\n"
    "DEADLINE: <2026-12-17 Thu 20:00> SCHEDULED: <2026-12-17 Thu 11:00>\n"
    ":PROPERTIES:\n"
    ":ID: sc-gamma\n"
    ":DEPENDS_ON: sc-alpha\n"
    ":TENANT_DOMAIN: lab-a\n"
    ":END:\n"
    "Scheduled lookahead scope opening at 11:00.\n\n"
    "* TODO [#A] Scope Foreign Tenant :physics:isolated:\n"
    "DEADLINE: <2026-12-17 Thu 20:00> SCHEDULED: <2026-12-17 Thu 08:00>\n"
    ":PROPERTIES:\n"
    ":ID: sc-foreign\n"
    ":TENANT_DOMAIN: lab-b\n"
    ":END:\n"
    "Cross-tenant scope that must receive zero quota under lab-a.\n"))

(def +ORG-MULTI-SCOPE-RECTIFIED+
  (string-append
    +ORG-MULTI-SCOPE+ "\n"
    "* DONE [#A] Witnessed Rectification of Gamma :quant:audit:\n"
    "DEADLINE: <2026-12-17 Thu 20:00> SCHEDULED: <2026-12-17 Thu 12:30>\n"
    ":PROPERTIES:\n"
    ":ID: sc-fix-gamma\n"
    ":RECTIFIES: sc-gamma\n"
    ":WITNESS_DIGEST: sha256:witness-001\n"
    ":TENANT_DOMAIN: lab-a\n"
    ":END:\n"
    "Verified audit rectifies obsolete Gamma scope.\n"))

(def (%quota-by-id qs sid)
  (let lp ((xs qs))
    (cond
      ((null? xs) #f)
      ((string=? (temporal-scope-quota-entry-scope-id (car xs)) sid) (car xs))
      (else (lp (cdr xs))))))

(def (%sum-quotas qs)
  (let lp ((xs qs) (acc 0))
    (if (null? xs) acc
      (lp (cdr xs) (fx+ acc (temporal-scope-quota-entry-quota-slots (car xs)))))))

(def (%eval-org-phase org-text vt focal-query)
  (let* ((doc   (ics-extract-org-epistemic-graph org-text "pbt/multi-scope.org"))
         (idx   (epistemic-build-org-graph-index (ics-org-sexpr-extracted-doc-epistemic-graph doc)))
         (ctx   (make-epistemic-mvcc-query-ctx vt vt 0 "lab-a" 2))
         (cplan (epistemic-resolve-causal-cut idx ctx focal-query))
         (cap   27)
         (dcap  (compute-default-scope-cap cap 4 +default-persistent-scope-pct-q16+))
         (dyn   (fx- cap dcap)))
    (let-values (((descs rev)
                  (epistemic-extract-temporal-scope-descriptors idx ctx 1 dyn cplan-opt: cplan)))
      (let* ((req-ten (temporal-scope-descriptor-tenant-hash (car descs)))
             (evs     (map (lambda (d) (evaluate-temporal-scope d req-ten 1 0 vt 100)) descs))
             (qs      (allocate-percentage-bounded-scope-quotas cap dcap evs)))
        (values cap dcap dyn qs rev cplan)))))

(def temporal-scope-expert-bridge-pbt-test
  (test-suite "Multi-Plane Org x GQL x Lineage x DRed x Ascent Temporal-Scope Bridge"

    (test-case "SCHEDULED advisory-only pre-warm, 3-way non-bloating quotas, DEADLINE expiry, DRed defeat, and tenant isolation"
      ;; Phase 1: vt=10:30 -> sc-gamma is SCHEDULED within lead window (advisory-only, q=0!), sc-foreign isolated (q=0!)
      (let-values (((cap dcap dyn qs1 _rev1 cplan1)
                    (%eval-org-phase +ORG-MULTI-SCOPE+ 202612171030 '(tag "physics"))))
        (check (epistemic-causal-cut-plan-focal-ids cplan1) => '("sc-alpha"))
        (check (fx+ dcap (%sum-quotas qs1)) => cap)
        (let ((qa (%quota-by-id qs1 "sc-alpha"))
              (qb (%quota-by-id qs1 "sc-beta"))
              (qg (%quota-by-id qs1 "sc-gamma"))
              (qf (%quota-by-id qs1 "sc-foreign")))
          (check (temporal-scope-quota-entry-lifecycle qa) => 'active)
          (check (temporal-scope-quota-entry-lifecycle qb) => 'active)
          (check (fx> (temporal-scope-quota-entry-quota-slots qa)
                      (temporal-scope-quota-entry-quota-slots qb)) => #t)
          (check (temporal-scope-quota-entry-lifecycle qg) => 'scheduled-prewarm)
          (check (temporal-scope-quota-entry-advisory-prewarm? qg) => #t)
          (check (temporal-scope-quota-entry-quota-slots qg) => 0)
          (check (temporal-scope-quota-entry-lifecycle qf) => 'isolated-mismatch)
          (check (temporal-scope-quota-entry-immediate-unload? qf) => #t)
          (check (temporal-scope-quota-entry-quota-slots qf) => 0)))

      ;; Phase 2a: vt=11:15 focal=sc-gamma -> focal gamma dominates 1-hop alpha & 2-hop beta (0 bloat!)
      (let-values (((cap dcap _dyn qs2 _rev2 cplan2)
                    (%eval-org-phase +ORG-MULTI-SCOPE+ 202612171115 '(tag "quant"))))
        (check (epistemic-causal-cut-plan-focal-ids cplan2) => '("sc-gamma"))
        (check (fx+ dcap (%sum-quotas qs2)) => cap)
        (let ((qa (%quota-by-id qs2 "sc-alpha"))
              (qb (%quota-by-id qs2 "sc-beta"))
              (qg (%quota-by-id qs2 "sc-gamma")))
          (check (temporal-scope-quota-entry-lifecycle qg) => 'active)
          (check (temporal-scope-quota-entry-lifecycle qb) => 'active)
          (check (fx> (temporal-scope-quota-entry-quota-slots qg)
                      (temporal-scope-quota-entry-quota-slots qa)) => #t)
          (check (fx>= (temporal-scope-quota-entry-quota-slots qa)
                       (temporal-scope-quota-entry-quota-slots qb)) => #t)))

      ;; Phase 2b: vt=11:15 focal=sc-alpha -> alpha focal + BOTH 1-hop neighbors (beta & gamma) active > 0!
      (let-values (((cap dcap _dyn qs2b _rev2b cplan2b)
                    (%eval-org-phase +ORG-MULTI-SCOPE+ 202612171115 '(tag "physics"))))
        (check (epistemic-causal-cut-plan-focal-ids cplan2b) => '("sc-alpha"))
        (check (fx+ dcap (%sum-quotas qs2b)) => cap)
        (let ((qa (%quota-by-id qs2b "sc-alpha"))
              (qb (%quota-by-id qs2b "sc-beta"))
              (qg (%quota-by-id qs2b "sc-gamma")))
          (check (fx> (temporal-scope-quota-entry-quota-slots qa) 0) => #t)
          (check (fx> (temporal-scope-quota-entry-quota-slots qg) 0) => #t)
          (check (fx> (temporal-scope-quota-entry-quota-slots qb) 0) => #t)))

      ;; Phase 3: vt=12:10 -> sc-beta DEADLINE expires -> immediate unload (q=0), freed slots flow to alpha + gamma
      (let-values (((cap dcap _dyn qs3 _rev3 _cp3)
                    (%eval-org-phase +ORG-MULTI-SCOPE+ 202612171210 '(tag "quant"))))
        (check (fx+ dcap (%sum-quotas qs3)) => cap)
        (let ((qb (%quota-by-id qs3 "sc-beta"))
              (qa (%quota-by-id qs3 "sc-alpha"))
              (qg (%quota-by-id qs3 "sc-gamma")))
          (check (temporal-scope-quota-entry-lifecycle qb) => 'retired-expired)
          (check (temporal-scope-quota-entry-immediate-unload? qb) => #t)
          (check (temporal-scope-quota-entry-quota-slots qb) => 0)
          (check (fx+ (temporal-scope-quota-entry-quota-slots qa)
                      (temporal-scope-quota-entry-quota-slots qg)) => (fx- cap dcap))))

      ;; Phase 4: vt=13:00 -> witnessed DRed :RECTIFIES: defeats sc-gamma -> alpha reclaims 100% of dynamic envelope!
      (let-values (((cap dcap dyn qs4 rev4 _cp4)
                    (%eval-org-phase +ORG-MULTI-SCOPE-RECTIFIED+ 202612171300 '(tag "physics"))))
        (check (pair? (member "sc-gamma" (memory-revision-receipt-all-retired-ids rev4))) => #t)
        (check (fx+ dcap (%sum-quotas qs4)) => cap)
        (let ((qa (%quota-by-id qs4 "sc-alpha"))
              (qg (%quota-by-id qs4 "sc-gamma"))
              (qx (%quota-by-id qs4 "sc-fix-gamma")))
          (check (temporal-scope-quota-entry-lifecycle qg) => 'retired-defeated)
          (check (temporal-scope-quota-entry-immediate-unload? qg) => #t)
          (check (temporal-scope-quota-entry-quota-slots qg) => 0)
          (check (temporal-scope-quota-entry-lifecycle qx) => 'retired-closed)
          (check (temporal-scope-quota-entry-quota-slots qx) => 0)
          (check (temporal-scope-quota-entry-quota-slots qa) => dyn))))

    (test-case "Batched :gerbil-ascent arbitration strictly protects DefaultScope and active seeds while retracting defeated scopes"
      (let* ((k-def0 (batched-layer-expert-key 0 10))
             (k-def1 (batched-layer-expert-key 0 11))
             (k-act0 (batched-layer-expert-key 0 21))
             (k-ret0 (batched-layer-expert-key 0 42))
             (k-ret1 (batched-layer-expert-key 1 42))
             (rep    (ascent-analyze-causal-experts-int
                       (list k-def0 k-def1 k-act0 k-ret0 k-ret1)
                       (list k-def0 k-def1)
                       '()
                       '()
                       (list k-act0)
                       (list k-ret0 k-ret1)
                       '()))
             (safe   (causal-expert-trigger-report-safe-evict rep))
             (retc   (causal-expert-trigger-report-retracted-cone rep)))
        ;; DefaultScope and active scope experts are NEVER in safe_evict!
        (check (not (memv k-def0 safe)) => #t)
        (check (not (memv k-def1 safe)) => #t)
        (check (not (memv k-act0 safe)) => #t)
        ;; Defeated/expired scope experts are in BOTH retracted_cone AND safe_evict!
        (check (and (memv k-ret0 retc) (memv k-ret0 safe) #t) => #t)
        (check (and (memv k-ret1 retc) (memv k-ret1 safe) #t) => #t)))))
