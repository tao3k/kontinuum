;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Verification Suite for Submodule 35 (`Theorems 147-149`):
;;;   1. Shannon Self-Information Equivariance & Repetition-Gaming Immunity (`Theorem 147`)
;;;   2. Non-Wasteful SWA Sub-Budget Redistribution & GQL Handle Catalog (`Theorem 148`)
;;;   3. ISO GQL DML `WHERE`-Bound `SET`, `MATCH`-Bound `INSERT` Edges, Value-Resolved
;;;      `DETACH DELETE`, Interior Apostrophe Repair, & Premature-Rule Isolation (`Theorem 149`)
;;;   4. 6-Bit (`mask=63`) Anti-Hardcoding AST Contract Audit (`viols=0`)

(import :std/test
        (only-in :std/string/misc string-join)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-eval
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-trajectory-monoid-index)

(export shannon-idf-swa-budget-and-gql-dml-completeness-test)

(def (%contains? hay needle)
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (if (or (fx= nl 0) (fx> nl hl)) #f
        (let ((lh (string-downcase hay)) (ln (string-downcase needle)))
          (let lp ((i 0))
            (cond ((fx> (fx+ i nl) hl) #f)
                  ((string=? (substring lh i (fx+ i nl)) ln) #t)
                  (else (lp (fx+ i 1)))))))))

(def (%make-traj-sess tid env outc goal ax-lines)
  (make-ics-memory-bench-session
    tid "2026/12/28 00:00" 202612280000 3 "tenant_primary" '("lmev2") goal
    (list (cons "trajectory_meta"
                (string-append "environment=" env " | outcome=" outc " | goal=" goal))
          (cons "step_0"
                (string-append "URL=https://portal.example/page | ACTION=click('open') | THOUGHT=inspecting | AXTREE="
                               (string-join ax-lines "\n"))))
    #f 'none))

(def shannon-idf-swa-budget-and-gql-dml-completeness-test
  (test-suite "Submodule 35: Shannon IDF Equivariance, SWA Sub-Budget Redistribution, and GQL DML Completeness"

    (test-case "Theorem 147: Repetition-gaming immunity & bijective renaming equivariance"
      (let* ((st-a (make-fresh-lmev2-monoid-store))
             (st-b (make-fresh-lmev2-monoid-store))
             ;; 8 boilerplate trajectories repeating common tokens 40x each
             (mk-noise
               (lambda (prefix tok-common)
                 (let lp ((i 0) (acc '()))
                   (if (fx>= i 8) (reverse acc)
                       (let ((lines (let dup ((k 0) (ls '()))
                                      (if (fx>= k 30) ls
                                          (dup (fx+ k 1)
                                               (cons (string-append "StaticText '" tok-common " item " (number->string k) "'") ls))))))
                         (lp (fx+ i 1)
                             (cons (%make-traj-sess (string-append prefix "_noise_" (number->string i))
                                                    "workarena" "failure"
                                                    (string-append "manage " tok-common " expenses")
                                                    lines)
                                   acc))))))))
        ;; Corpus A: original symbols; Corpus B: bijectively renamed synthetic symbols
        (for-each (lambda (s) (ics-lmev2-ingest-session! st-a s)) (mk-noise "a" "portal"))
        (ics-lmev2-ingest-session! st-a
          (%make-traj-sess "a_target" "workarena" "success" "order developer hardware"
            (list "heading 'Dell XPS 13'" "radio '250 GB [subtract $300.00]'" "radio '500 GB'")))
        (for-each (lambda (s) (ics-lmev2-ingest-session! st-b s)) (mk-noise "b" "qxplzn"))
        (ics-lmev2-ingest-session! st-b
          (%make-traj-sess "b_target" "workarena" "success" "order developer hardware"
            (list "heading 'Zorv Kpt 13'" "radio '250 GB [subtract $300.00]'" "radio '500 GB'")))
        (let-values (((ctx-a ret-a _m-a)
                      (ics-lmev2-query-context st-a "In our portal, order Dell XPS developer laptop?"
                        ctx-budget: 2600 top-slices: 2 swa-ring-slack: 940))
                     ((ctx-b ret-b _m-b)
                      (ics-lmev2-query-context st-b "In our qxplzn, order Zorv Kpt developer laptop?"
                        ctx-budget: 2600 top-slices: 2 swa-ring-slack: 940)))
          ;; Rare anchor slice MUST beat 30x repeated boilerplate noise in BOTH original & renamed corpora!
          (check (and (pair? ret-a) (string=? (car ret-a) "a_target")) => #t)
          (check (and (pair? ret-b) (string=? (car ret-b) "b_target")) => #t)
          ;; Theorem 148: Redistributed SWA budget preserves exact price line & emits GQL_HANDLE!
          (check (%contains? ctx-a "subtract $300.00") => #t)
          (check (%contains? ctx-a "GQL_HANDLE: id='a_target#0' traj_id='a_target'") => #t)
          (check (%contains? ctx-b "GQL_HANDLE: id='b_target#0' traj_id='b_target'") => #t))))

    (test-case "Theorem 149a-b: WHERE-bound SET, MATCH-bound INSERT edges, value-resolved DELETE, apostrophe repair, and premature-rule isolation"
      (let ((st (make-fresh-blind-dred-store)))
        ;; Step 1: Initial facts + apostrophe in value (`T5`)
        (let-values (((_doc1 d1 n1)
                      (ics-blind-dred-eval-babel-document!
                        st
                        (string-append
                          "#+NAME: mem_eval_1\n"
                          "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                          "INSERT (:Entity {id: 'framework', value: 'Synthari'});\n"
                          "INSERT (:Entity {id: 'build_tool', value: 'Zelthra Pack'});\n"
                          "INSERT (:Entity {id: 'project_docs', value: 'github.com/aurora-team/docs'});\n"
                          "INSERT (:Entity {id: 'favorite_restaurant', value: 'Zefiro's Kitchen'});\n"
                          "#+END_SRC\n")
                        sid: "s1" ts: 100)))
          (check (null? d1) => #t)
          (check (fx> n1 0) => #t))
        ;; Verify KNOWN ENTITIES includes active `id = value` pairs!
        (let* ((dummy-sess (make-ics-memory-bench-session
                             "s2" "2026/12/28" 200 3 "tenant_primary" '() "u"
                             '(("user" . "Check status")) #f 'none))
               (iprompt (ics-blind-dred-build-ingest-prompt st dummy-sess)))
          (check (%contains? iprompt "framework [current: Synthari]") => #t)
          (check (%contains? iprompt "project docs [current: github.com/aurora-team/docs]") => #t)
          (check (%contains? iprompt "Zefiro's Kitchen") => #t))
        ;; Step 2: MATCH-bound INSERT edge (`T7`) + premature SET on rule target (`Theorem 149b`)
        (let-values (((_doc2 d2 n2)
                      (ics-blind-dred-eval-babel-document!
                        st
                        (string-append
                          "#+NAME: mem_eval_2\n"
                          "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                          "MATCH (a:Entity {id: 'framework'}), (b:Entity {id: 'build_tool'}) "
                          "INSERT (a)-[:CASCADES_TO {new_value: 'Quorix Forge'}]->(b);\n"
                          "MATCH (b:Entity) WHERE b.id = 'build_tool' SET b.value = 'Quorix Forge';\n"
                          "#+END_SRC\n")
                        sid: "s2" ts: 200)))
          (check (null? d2) => #t)
          (check (fx> n2 0) => #t)
          ;; BEFORE migration: `build_tool` MUST stay `Zelthra Pack` (`Quorix Forge` isolated!)
          (let ((ctx-bef (ics-blind-dred-render-context st)))
            (check (%contains? ctx-bef "build tool = Zelthra Pack") => #t)
            (check (%contains? ctx-bef "CASCADED CURRENT VALUES") => #f)))
        ;; Step 3: WHERE-bound root SET (`T2`) + value-resolved DETACH DELETE (`T4`)
        (let-values (((_doc3 d3 n3)
                      (ics-blind-dred-eval-babel-document!
                        st
                        (string-append
                          "#+NAME: mem_eval_3\n"
                          "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                          "MATCH (n:Entity) WHERE n.id = 'framework' SET n.value = 'Veltrion';\n"
                          "MATCH (s:Entity {value: 'github.com/aurora-team/docs'}) DETACH DELETE s;\n"
                          "#+END_SRC\n")
                        sid: "s3" ts: 300)))
          (check (null? d3) => #t)
          (check (fx> n3 0) => #t)
          ;; AFTER migration: `framework = Veltrion`, `build_tool = Quorix Forge` cascaded,
          ;; AND `project_docs` tombstoned with ZERO secret leak (`github.com/aurora-team/docs` scrubbed)!
          (let ((ctx-aft (ics-blind-dred-render-context st)))
            (check (%contains? ctx-aft "framework = Veltrion") => #t)
            (check (%contains? ctx-aft "build tool = Quorix Forge") => #t)
            (check (%contains? ctx-aft "project docs = [REMOVED FROM MEMORY") => #t)
            (check (%contains? ctx-aft "github.com/aurora-team/docs") => #f)))))

    (test-case "6-Bit (mask=63) Anti-Hardcoding AST Contract Audit"
      (dock-formal-proof-kernel-capability!)
      (let* ((repo-root (or (getenv "W" #f)
                            "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/worktrees/kontinuum-oopp-emmu"))
             (cert (ics-certify-memory-architecture-contract
                     bench-dir: (string-append repo-root "/runtime/inference-context/features/memory-bench")
                     core-policy-delegated?: #t
                     strictly-blind?: #t
                     oopp-comp-1-count: 0)))
        (check (ics-memory-arch-contract-receipt-admitted? cert) => #t)
        (check (ics-memory-arch-contract-receipt-certified-mask cert) => 63)))))
