;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Test Suite for Constitutional Law 11:
;;;   - `reasoning/temporal-causality/epistemic-memory-belief-revision.ss`
;;; Strictly zero runtime/external-library imports.

(import :std/test
        :std/list/list
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision)

(export epistemic-memory-belief-revision-pure-pbt-test)

(def (%mk-mem-node id pid sub lv strat title tags vs ve kt auth props)
  (make-epistemic-org-node
    id pid sub lv strat title tags props '() '() '() #t
    +EPISTEMIC-MODE-COMMITTED+ 0 vs ve kt auth "tenant-mem"
    200 120 60 '()))

(def (%mk-mem-edge s d rel vs ve kt)
  (make-epistemic-lateral-edge s d rel +EPISTEMIC-MODE-COMMITTED+ 0 vs ve kt))

(def (%build-law11-dred-index)
  (let* ((nodes
          (list
            (%mk-mem-node "bug-1" #f "bug-1" 1 1 "Upstream Bug 1" '("bug") 1 1000 1 1 '())
            (%mk-mem-node "bug-2" #f "bug-2" 1 1 "Still Open Bug 2" '("bug") 1 1000 1 1 '())
            (%mk-mem-node "fix-1-witnessed" #f "fix-1-witnessed" 1 1 "Witnessed Fix 1" '("fix") 50 1000 50 1
                          '(("WITNESS_DIGEST" . "sha256:deadbeef")))
            (%mk-mem-node "fix-2-unwitnessed" #f "fix-2-unwitnessed" 1 1 "Unwitnessed Fix 2" '("fix") 50 1000 50 1 '())
            (%mk-mem-node "rumor-low-auth" #f "rumor-low-auth" 1 1 "Low-Auth Rumor" '("rumor") 50 1000 50 0
                          '(("EVIDENCE_ID" . "ev-rumor")))
            (%mk-mem-node "policy-hi-auth" #f "policy-hi-auth" 1 0 "High-Auth Policy" '("policy") 1 1000 1 3 '())
            (%mk-mem-node "wa-stale" #f "wa-stale" 1 1 "Single-Source Workaround" '("wa") 1 1000 1 1 '())
            (%mk-mem-node "wa-derived" #f "wa-derived" 1 1 "Transitive Derived Tactic" '("wa") 1 1000 1 1 '())
            (%mk-mem-node "wa-alt" #f "wa-alt" 1 1 "Alt-Supported Workaround" '("wa") 1 1000 1 1 '())
            (%mk-mem-node "zombie-a" #f "zombie-a" 1 1 "Circular Zombie A" '("zombie") 50 1000 50 1 '())
            (%mk-mem-node "zombie-b" #f "zombie-b" 1 1 "Circular Zombie B" '("zombie") 50 1000 50 1 '())))
         (edges
          (list
            (%mk-mem-edge "fix-1-witnessed" "bug-1" 'resolves 50 1000 50)
            (%mk-mem-edge "fix-2-unwitnessed" "bug-2" 'resolves 50 1000 50)
            (%mk-mem-edge "rumor-low-auth" "policy-hi-auth" 'rectifies 50 1000 50)
            (%mk-mem-edge "bug-1" "wa-stale" 'mitigates 1 1000 1)
            (%mk-mem-edge "wa-stale" "wa-derived" 'depends-on 1 1000 1)
            (%mk-mem-edge "bug-1" "wa-alt" 'mitigates 1 1000 1)
            (%mk-mem-edge "bug-2" "wa-alt" 'mitigates 1 1000 1)
            (%mk-mem-edge "bug-1" "zombie-a" 'mitigates 50 1000 50)
            (%mk-mem-edge "zombie-b" "zombie-a" 'depends-on 50 1000 50)
            (%mk-mem-edge "zombie-a" "zombie-b" 'depends-on 50 1000 50)))
         (nht (make-hash-table)))
    (for-each (lambda (n) (hash-put! nht (epistemic-org-node-id n) n)) nodes)
    (epistemic-build-org-graph-index (make-epistemic-org-graph nodes edges nht))))

(def epistemic-memory-belief-revision-pure-pbt-test
  (test-suite "Constitutional Law 11 — Pure Epistemic Memory DRed Belief Revision PBT"

    (test-case "1. Direct defeat authority dominance & witness gating (`Theorems ME-1a..1c`)"
      (let* ((low-n  (%mk-mem-node "low" #f "low" 1 1 "Low" '() 1 100 1 0 '(("WITNESS_DIGEST" . "w0"))))
             (mid-w  (%mk-mem-node "mw" #f "mw" 1 1 "MidW" '() 1 100 1 1 '(("EVIDENCE_ID" . "ev1"))))
             (mid-nw (%mk-mem-node "mnw" #f "mnw" 1 1 "MidNW" '() 1 100 1 1 '()))
             (hi-nw  (%mk-mem-node "hnw" #f "hnw" 1 1 "HiNW" '() 1 100 1 2 '()))
             (tgt-1  (%mk-mem-node "t1" #f "t1" 1 1 "Tgt1" '() 1 100 1 1 '()))
             (tgt-3  (%mk-mem-node "t3" #f "t3" 1 1 "Tgt3" '() 1 100 1 3 '())))
        (check (epistemic-memory-node-has-witness? low-n) => #t)
        (check (epistemic-memory-node-has-witness? mid-w) => #t)
        (check (epistemic-memory-node-has-witness? mid-nw) => #f)
        (check (epistemic-memory-admits-direct-defeat? low-n tgt-1 'rectifies) => #f)
        (check (epistemic-memory-admits-direct-defeat? mid-nw tgt-1 'resolves) => #f)
        (check (epistemic-memory-admits-direct-defeat? mid-w tgt-1 'resolves) => #t)
        (check (epistemic-memory-admits-direct-defeat? hi-nw tgt-1 'resolves) => #t)
        (check (epistemic-memory-admits-direct-defeat? mid-w tgt-1 'contradicts) => #f)
        (check (epistemic-memory-admits-direct-defeat? hi-nw tgt-1 'contradicts) => #t)
        (check (epistemic-memory-admits-direct-defeat? hi-nw tgt-3 'supersedes) => #f)
        (check (epistemic-memory-admits-direct-defeat? mid-w tgt-1 'invalidates) => #t)
        (check (epistemic-memory-admits-direct-defeat? mid-w tgt-1 'unknown-rel) => #f)))

    (test-case "2. Well-founded DRed LFP retires stale workarounds + circular zombies while preserving alt-supported memory"
      (let* ((idx  (%build-law11-dred-index))
             (ctx-after (make-epistemic-mvcc-query-ctx 100 100 0 "tenant-mem" 4))
             (rcpt (epistemic-memory-compute-dred-revision idx ctx-after))
             (retired (memory-revision-receipt-all-retired-ids rcpt))
             (grounded (memory-revision-receipt-grounded-visible-ids rcpt))
             (rederived (memory-revision-receipt-rederived-preserved-ids rcpt)))
        ;; bug-1 is defeated; wa-stale, wa-derived, zombie-a, zombie-b all retired!
        (check (and (member "bug-1" (memory-revision-receipt-direct-defeated-ids rcpt)) #t) => #t)
        (check (and (member "wa-stale" retired) #t) => #t)
        (check (and (member "wa-derived" retired) #t) => #t)
        (check (and (member "zombie-a" retired) #t) => #t)
        (check (and (member "zombie-b" retired) #t) => #t)
        ;; bug-2 survived unwitnessed fix-2, policy-hi-auth survived low-auth rumor, wa-alt rederived & preserved!
        (check (and (member "bug-2" grounded) #t) => #t)
        (check (and (member "policy-hi-auth" grounded) #t) => #t)
        (check (and (member "wa-alt" grounded) #t) => #t)
        (check (and (member "wa-alt" rederived) #t) => #t)
        (check (member "wa-alt" retired) => #f)
        (check (>= (memory-revision-receipt-rejected-low-auth-count rcpt) 1) => #t)
        (check (>= (memory-revision-receipt-rejected-unwitnessed-fix-cnt rcpt) 1) => #t)
        (check (>= (memory-revision-receipt-dred-iterations rcpt) 1) => #t)
        (check (hash-table? (memory-revision-receipt-defeat-reasons-ht rcpt)) => #t)
        ;; External defeat path also retires bug-2 and cascades to wa-alt!
        (let* ((rcpt-ext (epistemic-memory-compute-dred-revision
                           idx ctx-after
                           external-defeats: '(("bug-2" 3 "external-audit" "rule-ext"))))
               (ret-ext  (memory-revision-receipt-all-retired-ids rcpt-ext)))
          (check (and (member "bug-2" ret-ext) #t) => #t)
          (check (and (member "wa-alt" ret-ext) #t) => #t))))

    (test-case "3. Non-destructive bitemporal time-travel: at vt=10 before fix-1 (vt=50), bug-1 & wa-stale are still grounded"
      (let* ((idx (%build-law11-dred-index))
             (ctx-before (make-epistemic-mvcc-query-ctx 10 10 0 "tenant-mem" 4))
             (rcpt-before (epistemic-memory-compute-dred-revision idx ctx-before)))
        (check (memory-revision-receipt-all-retired-ids rcpt-before) => '())
        (check (and (member "bug-1" (memory-revision-receipt-grounded-visible-ids rcpt-before)) #t) => #t)
        (check (and (member "wa-stale" (memory-revision-receipt-grounded-visible-ids rcpt-before)) #t) => #t)
        (check (and (member "wa-alt" (memory-revision-receipt-grounded-visible-ids rcpt-before)) #t) => #t)))))
