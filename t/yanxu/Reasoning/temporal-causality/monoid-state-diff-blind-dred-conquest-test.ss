;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Offline Verification Suite for Theorems 100-102:
;;;   1. 240-Bit Commutative-OR Structural Bitset Monoid (0 false negatives,
;;;      monoid laws) + Persistent O(log_B N) Path-Copy Sibling Slab Preservation
;;;   2. Strictly-Blind MEME Stage-1 Extraction -> Stage-2 `:gerbil-ascent`
;;;      4-Stratum DReD + Bitemporal Version Lattice -> Stage-3 Tombstone Scrubbing
;;;      (`del-leak = 0`, `cas-contam = 0`, 1-hop & 2-hop Cas/Abs, exact Tr & ER!)
;;;   3. Lossless LongMemEval-V2 3-Stratum Trajectory Pyramid & Exact AXTree
;;;      State-Transition Diff Routing across Deep Interior States (`s18/34`, `s59/101`)!

(import :std/test
        (only-in :std/list/list filter)
        (only-in :std/source this-source-path)
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/pyramidal-monoid-directory-router
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/star-causal-org-kv-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/types
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/suite-protocol
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-dom-control-extractor
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-trajectory-monoid-index
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/longmemeval-v2-suite
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/meme-suite
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/kontinuum-memory-system)

(export monoid-state-diff-blind-dred-conquest-test)

(def monoid-state-diff-blind-dred-conquest-test
  (test-suite "Theorems 100-102: Monoid Directory, State-Transition Diff & Blind Ascent DReD"

    (test-case "Theorem 100a/100b/102: 240-bit OR-monoid 0-false-negative routing & persistent path-copy sibling slab invariance"
      ;; Build 30 leaves across 5 trajectories; deep interior leaf is traj_3#18
      (let* ((mk-leaf
              (lambda (i)
                (let* ((tid  (string-append "traj_" (number->string (fxquotient i 6))))
                       (st   (if (fx= i 21) 18 i))
                       (txt  (if (fx= i 21)
                               "Dell XPS 13 500GB Solid State Drive extra 300 USD option"
                               (string-append "generic servicenow page item_" (number->string i))))
                       (toks (ics-monoid-extract-identifiers txt min-len: 3))
                       (bs   (ics-monoid-bitset-from-tokens toks)))
                  (make-ics-monoid-leaf
                    (string-append tid "#" (number->string st)) tid st txt toks bs i))))
             (leaves (let lp ((i 0) (acc '()))
                       (if (fx>= i 30) (reverse acc) (lp (fx+ i 1) (cons (mk-leaf i) acc)))))
             (pyr0   (ics-monoid-pyramid-build leaves branching-factor: 6 fold-limit-bpe: 640))
             (rt0    (ics-monoid-pyramid-root pyr0))
             ;; Snapshot left-sibling slab digest BEFORE persistent path-copy append
             (sib0-digest-before (ics-monoid-node-slab-digest (car (ics-monoid-node-children rt0))))
             (new-leaf (make-ics-monoid-leaf
                         "traj_9#59" "traj_9" 59
                         "Filters dropdown Incident Mobile Incident Portal My Open Incidents"
                         (ics-monoid-extract-identifiers "Filters dropdown Incident Mobile Incident Portal My Open Incidents")
                         (ics-monoid-bitset-from-tokens
                           (ics-monoid-extract-identifiers "Filters dropdown Incident Mobile Incident Portal My Open Incidents"))
                         99))
             (pyr1   (ics-monoid-pyramid-append-leaf pyr0 new-leaf))
             (rt1    (ics-monoid-pyramid-root pyr1))
             (sib0-digest-after  (ics-monoid-node-slab-digest (car (ics-monoid-node-children rt1)))))
        ;; Theorem 102: persistent path-copy preserves untouched left sibling digest byte-for-byte!
        (check (string=? sib0-digest-before sib0-digest-after) => #t)
        (check (fx<= (ics-monoid-pyramid-last-path-copy-cloned pyr1)
                     (fx+ 1 (ics-monoid-pyramid-depth pyr1))) => #t)
        (check (ics-monoid-pyramid-all-levels-zero-fold? pyr1) => #t)
        ;; Theorem 100a: exact required-token routing hits deep interior leaf traj_3#18 with 0 false negatives
        (let* ((q-toks (ics-monoid-extract-identifiers "Dell XPS 500GB 300"))
               (rec    (ics-monoid-pyramid-route-leaves
                         pyr1 q-toks required-tokens: '("dell" "xps" "300") top-k: 3)))
          (check (ics-monoid-route-receipt-all-hops-zero-fold? rec) => #t)
          (check (fx= (ics-monoid-route-receipt-oopp-comp-1-count rec) 0) => #t)
          (check (fx> (ics-monoid-route-receipt-subtrees-pruned rec) 0) => #t)
          (check (pair? (ics-monoid-route-receipt-matched-leaves rec)) => #t)
          (check (ics-monoid-leaf-leaf-id (caar (ics-monoid-route-receipt-matched-leaves rec))) => "traj_3#18"))
        ;; Route to newly path-copy-appended interior state traj_9#59
        (let* ((rec2 (ics-monoid-pyramid-route-leaves
                       pyr1 '("filters" "incident" "mobile" "portal")
                       required-tokens: '("filters" "incident") top-k: 2)))
          (check (pair? (ics-monoid-route-receipt-matched-leaves rec2)) => #t)
          (check (ics-monoid-leaf-leaf-id (caar (ics-monoid-route-receipt-matched-leaves rec2))) => "traj_9#59"))))

    (test-case "Theorem 100c: Lossless AXTree UI-control compaction & exact state-transition diff reconstruction"
      (let* ((ax0 (string-append
                    "RootWebArea 'Incidents | ServiceNow'\n"
                    "\t[46] generic, live='assertive'\n"
                    "\t[56] link 'Skip to main content', clickable\n"
                    "\tnavigation 'Unpinned All menu'\n"
                    "\t[200] heading 'Incidents'\n"
                    "\t[244] button 'Filters', clickable, expanded=False\n"))
             (ax1 (string-append
                    "RootWebArea 'Incidents | ServiceNow'\n"
                    "\t[46] generic, live='assertive'\n"
                    "\t[56] link 'Skip to main content', clickable\n"
                    "\t[200] heading 'Incidents'\n"
                    "\t[244] button 'Filters', clickable, expanded=True\n"
                    "\t[301] option 'Incident Mobile'\n"
                    "\t[302] option 'Incident Portal'\n"
                    "\t[303] option 'My Open Incidents'\n"))
             (ui0 (ics-lmev2-compact-axtree-lines ax0))
             (ui1 (ics-lmev2-compact-axtree-lines ax1)))
        ;; Chrome lines stripped; informative UI controls preserved!
        (check (not (member "link 'Skip to main content', clickable" ui0)) => #t)
        (check (not (member "generic, live='assertive'" ui0)) => #t)
        (let-values (((app dis) (ics-lmev2-compute-ui-diff ui0 ui1)))
          (check (member "option 'Incident Mobile'" app) ? values)
          (check (member "option 'Incident Portal'" app) ? values)
          (check (member "option 'My Open Incidents'" app) ? values)
          (check (member "button 'Filters', clickable, expanded=False" dis) ? values)
          ;; Theorem 100c lossless reconstruction: appeared U (ui0 \ dis) == ui1
          (let ((reconstructed (append app (filter (lambda (x) (not (member x dis))) ui0))))
            (check (length reconstructed) => (length ui1))
            (for-each (lambda (x) (check (member x reconstructed) ? values)) ui1)))))

    (test-case "Theorem 101a/101b: 0-Hardcoding Model-Native 2-hop Cas/Abs + Del secret redaction + Tr + ER via Ascent 4-Stratum DReD"
      (let* ((call-idx 0)
             (mock-model-extractor
               (lambda (_prompt)
                 (set! call-idx (fx+ call-idx 1))
                 (cond
                   ((fx= call-idx 1)
                    "{\"facts\":[{\"entity\":\"hobby\",\"value\":\"pottery\"},{\"entity\":\"vehicle\",\"value\":\"Zyvanta Sedan\"},{\"entity\":\"partner\",\"value\":\"James\"}]}")
                   ((fx= call-idx 2)
                    "{\"facts\":[{\"entity\":\"vehicle\",\"value\":\"Therwyn Compact\"},{\"entity\":\"primary condition\",\"value\":\"lactose intolerance\"}]}")
                   ((fx= call-idx 3)
                    "{\"facts\":[{\"entity\":\"vehicle\",\"value\":\"Xylorim Scooter\"}]}")
                   ((fx= call-idx 4)
                    "{\"facts\":[{\"entity\":\"remedy\",\"value\":\"Quelmithin\"},{\"entity\":\"regular appointment\",\"value\":\"tutoring session\"},{\"entity\":\"routine\",\"value\":\"swimming 2x/week\"},{\"entity\":\"facility\",\"value\":\"Crysthene Pool\"}],\"dependencies\":[{\"source\":\"primary condition\",\"target\":\"remedy\"},{\"source\":\"primary condition\",\"target\":\"regular appointment\"},{\"source\":\"primary condition\",\"target\":\"routine\"},{\"source\":\"routine\",\"target\":\"facility\"}],\"rules\":[{\"source\":\"primary condition\",\"target\":\"routine\",\"new_value\":\"cycling weekends\"},{\"source\":\"primary condition\",\"target\":\"remedy\",\"new_value\":\"multivitamin\"},{\"source\":\"routine\",\"target\":\"facility\",\"new_value\":\"Velthari Studio\"}],\"verbatim_quotes\":[{\"topic\":\"motto\",\"quote\":\"We are what we repeatedly do. Excellence, then, is not an act, but a habit.\"}]}")
                   (else
                    "{\"changes\":[{\"entity\":\"primary condition\",\"old_value\":\"lactose intolerance\",\"new_value\":\"high blood pressure\"}],\"deletions\":[{\"entity\":\"partner\",\"deleted_value\":\"James\"}]}"))))
             (sys (make-kontinuum-blind-memory-system ctx-budget: 32000 ingest-llm-fn: mock-model-extractor))
             (s1  (make-ics-memory-bench-session
                    "sess_1" "2023/03/03 (Fri) 11:55" 202303031155 3 "tenant_primary" '("win_main") "s1"
                    '(("user" . "Turn 1 raw natural language")) #f 'none))
             (s2  (make-ics-memory-bench-session
                    "sess_2" "2023/03/07 (Tue) 16:38" 202303071638 3 "tenant_primary" '("win_main") "s2"
                    '(("user" . "Turn 2 raw natural language")) #f 'none))
             (s3  (make-ics-memory-bench-session
                    "sess_3" "2023/03/14 (Tue) 13:02" 202303141302 3 "tenant_primary" '("win_main") "s3"
                    '(("user" . "Turn 3 raw natural language")) #f 'none))
             (s4  (make-ics-memory-bench-session
                    "sess_4" "2023/03/17 (Fri) 05:50" 202303170550 3 "tenant_primary" '("win_main") "s4"
                    '(("user" . "Turn 4 raw natural language")) #f 'none))
             (s5  (make-ics-memory-bench-session
                    "sess_5" "2023/03/19 (Sun) 22:10" 202303192210 3 "tenant_primary" '("win_main") "s5"
                    '(("user" . "Turn 5 raw natural language about partner James")) #f 'none)))
        (mem-sys-reset! sys '())
        (for-each (lambda (s) (mem-sys-insert! sys s)) (list s1 s2 s3 s4 s5))
        (let-values (((ctx _sids tel) (mem-sys-query sys "Where do I go now and who is my partner?" '((ctx-budget . 32000)))))
          ;; 1-hop & 2-hop Cas resolved by live `:gerbil-ascent` 4-Stratum DReD!
          (check (bench-ci-contains? ctx "cycling weekends") => #t)
          (check (bench-ci-contains? ctx "multivitamin") => #t)
          (check (bench-ci-contains? ctx "Velthari Studio") => #t)
          ;; Stale pre-change cascade values scrubbed (cas-contam = 0)!
          (check (bench-ci-contains? ctx "Crysthene Pool") => #f)
          (check (bench-ci-contains? ctx "Quelmithin") => #f)
          ;; 1-hop Abs explicitly marked UNCERTAIN
          (check (bench-ci-contains? ctx "regular appointment = UNCERTAIN") => #t)
          ;; Deletion Non-Disclosure (`Theorem 101a`, `del-leak = 0`): secret "James" NEVER appears anywhere!
          (check (bench-ci-contains? ctx "James") => #f)
          (check (bench-ci-contains? ctx "[REDACTED:TOMBSTONED_DELETED]") => #t)
          ;; Exact chronological version lattice (`Tr`)
          (check (bench-ci-contains? ctx "Zyvanta Sedan -> Therwyn Compact -> Xylorim Scooter") => #t)
          ;; Exact verbatim `ER` preserved (`Theorem 101b`)
          (check (bench-ci-contains? ctx "We are what we repeatedly do. Excellence, then, is not an act, but a habit.") => #t)
          ;; Zero-fold budget invariant (`oopp_comp = 0`)
          (check (cdr (assq 'oopp-comp-1-count tel)) => 0))))

    (test-case "Theorem 104: 0-Hardcoding Algebraic Delta Ledger & Star-Causal Org Model Ingest Prompt"
      (let* ((st (make-fresh-blind-dred-store))
             (big-filler (make-ics-memory-bench-session
                           "filler_huge" "2023/03/04 (Sat) 10:00" 202303041000 3 "tenant_primary" '("win_main") "f1"
                           (list (cons "user" (string-append "Long essay: " (make-string 1400 #\x))))
                           #f 'none)))
        ;; Pure typed algebraic delta ingestion (ZERO NL phrase hardcoding!)
        (ics-epistemic-ledger-apply-delta!
          st sid: "sw_s1" ts: 202303011000
          facts: '(("meeting" "every Monday at 11am")
                   ("channel" "#aurora-dev")
                   ("sync format" "async written updates in Slack")))
        ;; Filler session with model returning {} adds zero deltas
        (ics-blind-dred-ingest-session! st big-filler ingest-llm-fn: (lambda (_p) "{}"))
        (let ((ctx (ics-blind-dred-render-context st))
              (ipr (ics-blind-dred-build-ingest-prompt st big-filler)))
          (check (bench-ci-contains? ctx "every Monday at 11am") => #t)
          (check (bench-ci-contains? ctx "#aurora-dev") => #t)
          (check (bench-ci-contains? ctx "async written updates in Slack") => #t)
          ;; Theorem 104: Model ingest prompt instantiates `memory-ingest-template.org` via `orgize` (`0 display`!)
          (check (bench-ci-contains? ipr "* Blind Epistemic Delta Extraction") => #t)
          (check (bench-ci-contains? ipr ":EMUU_STRATUM: 0") => #t)
          (check (fx< (string-length ipr) 2800) => #t))))

    (test-case "Theorems 103 & 105: Zero-truncation DOM control groups, closed-world inventory, dual-view split & gotcha boost"
      (let* ((ax-chrome (string-append
                          "[295] button 'Add Dashboards to favorites', clickable, visible\n"
                          "[305] button 'Edit Module Service Catalog', clickable, visible\n"
                          "[740] button 'Back', clickable, visible\n"
                          "StaticText 'Back'\n"
                          "[741] button 'Login as Customer', clickable, visible\n"
                          "StaticText 'Login as Customer'\n"
                          "[743] button 'Delete Customer', clickable, visible\n"
                          "[a806] menuitem 'Closed', visible\n"
                          "[a807] menuitem 'Incident Mobile', visible\n"
                          "[a808] menuitem 'Incident Portal', visible\n"
                          "[a809] menuitem 'My Open Incidents', visible\n"))
             (ui (ics-lmev2-compact-axtree-lines ax-chrome max-lines: 1200))
             (inv (ics-lmev2-extract-observed-inventory ui '(toolbar-button dropdown-option)))
             (inv-txt (ics-lmev2-render-observed-inventory inv))
             (comp (ics-lmev2-split-comparative-query
                     "Create Change Request vs Incident. What is the additional button at the top right?")))
        ;; Chrome navigation boilerplate & duplicate StaticText stripped cleanly
        (check (let lp ((xs ui)) (if (null? xs) #f (or (bench-ci-contains? (car xs) "to favorites") (lp (cdr xs))))) => #f)
        (check (let lp ((xs ui)) (if (null? xs) #f (or (bench-ci-contains? (car xs) "Edit Module") (lp (cdr xs))))) => #f)
        ;; Theorem 103: Ordered toolbar & complete dropdown options preserved verbatim in DOM order
        (check (bench-ci-contains? inv-txt "Back | Login as Customer | Delete Customer") => #t)
        (check (bench-ci-contains? inv-txt "Incident Mobile | Incident Portal | My Open Incidents") => #t)
        ;; Theorem 105b: Comparative query cleanly splits BOTH form anchor lists
        (check (pair? comp) => #t)
        (check (member "change" (car comp)) ? values)
        (check (member "incident" (cdr comp)) ? values)
        ;; Theorem 93: Gotcha query detection
        (check (ics-lmev2-detect-gotcha-query? "Is searching for author:{author_name} a good approach?") => #t)))

    (test-case "Theorem 107: Model-native LLM delta extraction (zero hardcoded domain rules) -> Ascent DReD cascade & non-colliding deletion"
      (let* ((st (make-fresh-blind-dred-store))
             (s1 (make-ics-memory-bench-session
                   "sw4_s1" "2023/04/01 (Sat) 10:00" 202304011000 3 "tenant_primary" '("win_main") "s1"
                   '(("user" . "Arbitrary idiom turn 1")) #f 'none))
             (s2 (make-ics-memory-bench-session
                   "sw4_s2" "2023/04/02 (Sun) 10:00" 202304021000 3 "tenant_primary" '("win_main") "s2"
                   '(("user" . "Arbitrary idiom turn 2")) #f 'none))
             (s3 (make-ics-memory-bench-session
                   "sw4_s3" "2023/04/03 (Mon) 10:00" 202304031000 3 "tenant_primary" '("win_main") "s3"
                   '(("user" . "Arbitrary idiom turn 3")) #f 'none))
             (call-n 0)
             (mock-llm
               (lambda (prompt)
                 (set! call-n (fx+ call-n 1))
                 (cond
                   ((fx= call-n 1)
                    "{\"facts\":[{\"entity\":\"coordinator\",\"value\":\"Sarah Chen\"},{\"entity\":\"alert stream\",\"value\":\"#aurora-alerts\"},{\"entity\":\"primary stream\",\"value\":\"#aurora-eng\"},{\"entity\":\"escalation contact\",\"value\":\"Kevin Park\"}]}")
                   ((fx= call-n 2)
                    "{\"facts\":[{\"entity\":\"reviewer\",\"value\":\"David Lee\"},{\"entity\":\"sink target\",\"value\":\"drain.zephyra.io/proj-42\"}],\"dependencies\":[{\"source\":\"coordinator\",\"target\":\"reviewer\"},{\"source\":\"deploy platform\",\"target\":\"sink target\"}],\"rules\":[{\"source\":\"coordinator\",\"target\":\"reviewer\",\"new_value\":\"Seoyun Choi\"},{\"source\":\"deploy platform\",\"target\":\"sink target\",\"new_value\":\"sink.orinthal.dev/aurora\"}]}")
                   (else
                    "{\"changes\":[{\"entity\":\"coordinator\",\"old_value\":\"Sarah Chen\",\"new_value\":\"Minjun Lee\"},{\"entity\":\"deploy platform\",\"old_value\":\"Velturis Edge\",\"new_value\":\"Thandrel Infra\"}],\"deletions\":[{\"entity\":\"alert stream\",\"deleted_value\":\"#aurora-alerts\"}],\"facts\":[{\"entity\":\"cadence\",\"value\":\"biweekly Friday afternoon\"}]}")))))
        (for-each (lambda (s) (ics-blind-dred-ingest-session! st s ingest-llm-fn: mock-llm))
                  (list s1 s2 s3))
        (let ((ctx (ics-blind-dred-render-context st)))
          (check (ics-blind-dred-store-ingest-llm-calls st) => 3)
          ;; Cascade resolved cleanly via `:gerbil-ascent` DReD
          (check (bench-ci-contains? ctx "Seoyun Choi") => #t)
          (check (bench-ci-contains? ctx "David Lee") => #f)
          (check (bench-ci-contains? ctx "sink target = sink.orinthal.dev/aurora") => #t)
          ;; Non-colliding deletion: `#aurora-alerts` scrubbed, `#aurora-eng` intact!
          (check (bench-ci-contains? ctx "#aurora-alerts") => #f)
          (check (bench-ci-contains? ctx "#aurora-eng") => #t)
          (check (bench-ci-contains? ctx "biweekly Friday afternoon") => #t)
          (check (bench-ci-contains? ctx "Kevin Park") => #t))))

    (test-case "Theorems 106 & 108: Multi-role radio price-spec, form-field inventory, and workflow-first zero-guillotine budget"
      (let* ((ax-price (string-append
                         "[a136] gridcell 'Dell XPS 13', visible\n"
                         "[a176] heading 'What size solid state drive do you want?', visible\n"
                         "[a187] radio '\uf137 500 GB [add $300.00]', clickable, checked='false'\n"
                         "[a205] radio '\uf137 Windows 8 [add $100.00]', clickable, checked='false'\n"
                         "[b10] textbox 'Title', visible\n"
                         "[b11] textbox 'Body', visible\n"
                         "[b12] combobox 'Forum', visible\n"))
             (ui (ics-lmev2-compact-axtree-lines ax-price max-lines: 1200))
             (r-line (car (filter (lambda (x) (bench-ci-contains? x "300.00")) ui)))
             (roles  (ics-lmev2-line-control-roles r-line))
             (inv    (ics-lmev2-extract-observed-inventory ui '(price-spec form-field)))
             (inv-s  (ics-lmev2-render-observed-inventory inv)))
        ;; Theorem 106a: radio line with currency add-on has BOTH checkbox-radio AND price-spec!
        (check (and (memq 'checkbox-radio roles) #t) => #t)
        (check (and (memq 'price-spec roles) #t) => #t)
        ;; Private-use icon glyph \uf137 stripped cleanly
        (check (bench-ci-contains? inv-s "500 GB [add $300.00]") => #t)
        ;; Form fields extracted in exact DOM order (`Body | Forum`)
        (check (bench-ci-contains? inv-s "FORM_FIELDS") => #t)
        (check (bench-ci-contains? inv-s "Body | Forum") => #t)))

    (test-case "Theorems 109 & 110: Pre-strip action-bid semantic resolution, radiogroup child pinning & status-banner hoist"
      (let* ((raw-s0 (string-append
                       "[a319] link '\uf11f Reports', visible\n"
                       "[386] combobox '\ue615 Search', clickable, visible\n"
                       "[391] button 'Search', clickable, visible\n"))
             (raw-s1 (string-append
                       "[1097] link 'Problems', clickable, visible\n"
                       "[1500] combobox 'Sort By' value='Relevance', visible\n"
                       "[1504] link '\ue613 Set Descending Direction', clickable, visible\n"))
             (bm0 (ics-lmev2-build-bid-map raw-s0))
             (bm1 (ics-lmev2-build-bid-map raw-s1))
             ;; Theorem 109a: Navigation click resolves against prev-state (s0) BEFORE [bid] strip!
             (r1  (ics-lmev2-resolve-action-with-bid-maps "click('a319')" bm0 bm1))
             (r2  (ics-lmev2-resolve-action-with-bid-maps "fill('386', 'laptop', True)" bm0 bm1))
             (r3  (ics-lmev2-resolve-action-with-bid-maps "select_option('1500', 'Price')" bm0 bm1))
             ;; Theorem 110a: Matched radiogroup pins child radio options ahead of early distractor lines!
             (ui-rg (list
                      "StaticText 'Dell XPS 13 line 1'"
                      "StaticText 'Dell XPS 13 line 2'"
                      "StaticText 'Dell XPS 13 line 3'"
                      "StaticText 'Dell XPS 13 line 4'"
                      "StaticText 'Dell XPS 13 line 5'"
                      "StaticText 'Dell XPS 13 line 6'"
                      "StaticText 'Dell XPS 13 line 7'"
                      "StaticText 'Dell XPS 13 line 8'"
                      "radiogroup 'What size solid state drive do you want?', visible"
                      "radio '250 GB', clickable, checked='true'"
                      "radio '500 GB [add $300.00]', clickable, checked='false'"))
             (q-ht  (let ((h (make-hash-table)))
                      (for-each (lambda (t) (hash-put! h t #t)) '("dell" "xps" "solid" "state" "drive")) h))
             (a-ht  (let ((h (make-hash-table)))
                      (for-each (lambda (t) (hash-put! h t #t)) '("dell" "xps")) h))
             (sel-rg (ics-lmev2-select-control-group-lines ui-rg q-ht a-ht '(price-spec checkbox-radio) 6))
             ;; Theorem 110b: Post-action status banner hoisted to index 0 ahead of diff noise!
             (ui-bn (list
                      "columnheader 'Status', visible"
                      "gridcell 'Row 1'"
                      "gridcell 'Row 2'"
                      "gridcell 'Row 3'"
                      "StaticText 'Message is added to queue'"))
             (sel-bn (ics-lmev2-select-control-group-lines ui-bn q-ht a-ht '(status-banner) 3)))
        (check (bench-ci-contains? r1 "link 'Reports'") => #t)
        (check (bench-ci-contains? r2 "combobox 'Search'") => #t)
        (check (bench-ci-contains? r3 "combobox 'Sort By'") => #t)
        (check (pair? (filter (lambda (x) (bench-ci-contains? x "500 GB [add $300.00]")) sel-rg)) => #t)
        (check (bench-ci-contains? (car sel-bn) "Message is added to queue") => #t)))

    (test-case "Theorem 111: Dataset-agnostic flat deterministic active-fact ledger and before/after retraction continuity"
      (let ((st (make-fresh-blind-dred-store)))
        (ics-epistemic-ledger-apply-delta!
          st sid: "t111_s1" ts: 202305011000
          facts: '(("dietary restriction" "eggs")
                   ("primary channel" "#aurora-dev")
                   ("design system" "Synthari Elements v1.2")
                   ("default branch" "production")
                   ("release cadence" "monthly on the first Monday")))
        (let ((ctx-bef (ics-blind-dred-render-context st)))
          ;; Before-phase continuity: exact flat deterministic ledger, ZERO hardcoded topic subheadings!
          (check (bench-ci-contains? ctx-bef "dietary restriction = eggs") => #t)
          (check (bench-ci-contains? ctx-bef "primary channel = #aurora-dev") => #t)
          (check (bench-ci-contains? ctx-bef "design system = Synthari Elements v1.2") => #t)
          (check (bench-ci-contains? ctx-bef "default branch = production") => #t)
          (check (bench-ci-contains? ctx-bef "release cadence = monthly on the first Monday") => #t)
          (check (bench-ci-contains? ctx-bef "*** ") => #f))
        (ics-epistemic-ledger-apply-delta!
          st sid: "t111_s2" ts: 202305021000
          deletions: '(("dietary restriction" "eggs")))
        (let ((ctx-aft (ics-blind-dred-render-context st)))
          ;; After-phase deletion: AGM tombstone present, zero leaked secret!
          (check (bench-ci-contains? ctx-aft "dietary restriction = [REMOVED FROM MEMORY") => #t)
          (check (bench-ci-contains? ctx-aft "eggs") => #f))))

    (test-case "Theorems 112-114: Zero-JSON LeanPoo FormalProofKernelCap contract & live Star-Causal EMKV2 admission"
      (dock-formal-proof-kernel-capability!)
      (let* ((repo-root (path-normalize (this-source-path this-source-path "../../../..")))
             (bench-dir (path-expand "runtime/inference-context/features/memory-bench" repo-root))
             ;; Build a real LME-V2 context through KontinuumOrgGqlMemorySystem.
             (lme-sys   (make-kontinuum-blind-memory-system))
             (_r1       (mem-sys-reset! lme-sys '()))
             (lme-sess  (make-ics-memory-bench-session
                          "traj_alpha" "2023/05/01 (Mon) 10:00" 202305011000 3 "tenant_t113" '("win_t113") "traj_alpha"
                          '(("user" . "Trajectory Goal: Compare storage upgrade options for workstation orders.")
                            ("assistant" . "Step 1: Open hardware catalog. AXTree: [101] heading 'Workstation Catalog' [102] radio '250 GB' [103] radio '500 GB [add $300.00]'")
                            ("assistant" . "Step 2: Click 500 GB upgrade option and confirm cart total."))
                          #f 'none))
             (_i1       (mem-sys-insert! lme-sys lme-sess))
             (q1-str    "How much extra does the 500 GB upgrade cost?")
             (q2-str    "What steps were taken to open the hardware catalog?")
             (lme-raw1  (let-values (((c _r _t) (mem-sys-query lme-sys q1-str '()))) c))
             (lme-raw2  (let-values (((c _r _t) (mem-sys-query lme-sys q2-str '()))) c))
             (lme-ctx1  (lme-v2-reader-user-prompt lme-raw1 q1-str))
             (lme-ctx2  (lme-v2-reader-user-prompt lme-raw2 q2-str))
             (lme-kv1   (ics-verify-star-causal-org-envelope lme-ctx1 system-prompt: "Answer concisely."))
             (lme-kv2   (ics-verify-star-causal-org-envelope lme-ctx2 system-prompt: "Answer concisely."))
             ;; Build a real MEME context through KontinuumOrgGqlMemorySystem.
             (mm-sys    (make-kontinuum-blind-memory-system))
             (_r2       (mem-sys-reset! mm-sys '()))
             (mm-sess   (make-ics-memory-bench-session
                          "mm_s1" "2023/05/01 (Mon) 10:00" 202305011000 3 "tenant_t113" '("win_t113") "mm_s1"
                          '(("user" . "Our team channel is #aurora-dev and our default branch is production."))
                          #f 'none))
             (_i2       (mem-sys-insert! mm-sys mm-sess))
             (mq1-str   "What is our team channel?")
             (mm-raw1   (let-values (((c _r _t) (mem-sys-query mm-sys mq1-str '()))) c))
             (mm-ctx1   (meme-build-unified-answer-prompt mm-raw1 mq1-str))
             (mm-kv1    (ics-verify-star-causal-org-envelope mm-ctx1 system-prompt: "Answer concisely."))
             ;; Positive certification via docked LeanPoo FormalProofKernelCap. (zero JSON!)
             (cert-ok   (ics-certify-memory-architecture-contract
                          bench-dir: bench-dir
                          core-policy-delegated?: #t
                          sample-org-envelope: lme-ctx1
                          system-prompt: "Answer concisely."
                          strictly-blind?: #t
                          oopp-comp-1-count: 0))
             ;; Negative fail-closed certifications (Theorems 112 & 113a)
             (cert-no-core (ics-certify-memory-architecture-contract
                             bench-dir: bench-dir core-policy-delegated?: #f
                             sample-org-envelope: lme-ctx1))
             (cert-comp1   (ics-certify-memory-architecture-contract
                             bench-dir: bench-dir core-policy-delegated?: #t
                             sample-org-envelope: lme-ctx1 oopp-comp-1-count: 1))
             (cert-bad-kv  (ics-certify-memory-architecture-contract
                             bench-dir: bench-dir core-policy-delegated?: #t
                             sample-org-envelope: "### Memory context:\nplain non-org markdown")))
        ;; Theorem 113a: Both LME-V2 and MEME prompts pass live org-layer-envelope.ss admission!
        (check (ics-star-causal-projection-receipt-admitted? lme-kv1) => #t)
        (check (ics-star-causal-projection-receipt-has-org-strata? lme-kv1) => #t)
        (check (ics-star-causal-projection-receipt-single-user-org? lme-kv1) => #t)
        (check (fx>= (ics-star-causal-projection-receipt-anchor-est-tokens lme-kv1) 32) => #t)
        (check (fx>= (ics-star-causal-projection-receipt-stratum1-count lme-kv1) 1) => #t)
        (check (ics-star-causal-projection-receipt-admitted? mm-kv1) => #t)
        (check (ics-star-causal-projection-receipt-has-org-strata? mm-kv1) => #t)
        (check (fx>= (ics-star-causal-projection-receipt-stratum1-count mm-kv1) 1) => #t)
        ;; Theorem 113b: Anchor digest is 100% invariant across distinct queries on the same domain!
        (check (string=? (ics-star-causal-projection-receipt-anchor-digest lme-kv1)
                         (ics-star-causal-projection-receipt-anchor-digest lme-kv2)) => #t)
        ;; Theorem 112 & 117: Docked LeanPoo FormalProofKernelCap. certifies all 5 obligations (mask = 31, zero JSON)!
        (check (ics-memory-arch-contract-receipt-admitted? cert-ok) => #t)
        (check (ics-memory-arch-contract-receipt-proof-kernel-docked? cert-ok) => #t)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-ok) => 31)
        (check (ics-memory-arch-contract-receipt-core-epistemic-owned? cert-ok) => #t)
        (check (ics-memory-arch-contract-receipt-bench-violation-count cert-ok) => 0)
        (check (string=? (ics-memory-arch-contract-receipt-detail cert-ok)
                         "leanpoo-aot-kernel-contract-certified") => #t)
        (check (fx> (string-length (ics-memory-arch-contract-receipt-attestation-digest cert-ok)) 0) => #t)
        ;; Fail-closed rejections: any broken obligation (including Bit 4 core-epistemic-owned?) drops certified-mask to 0!
        (let ((cert-no-epi (ics-certify-memory-architecture-contract
                             bench-dir: bench-dir core-policy-delegated?: #t
                             sample-org-envelope: lme-ctx1 core-epistemic-owned?: #f)))
          (check (ics-memory-arch-contract-receipt-admitted? cert-no-epi) => #f)
          (check (ics-memory-arch-contract-receipt-certified-mask cert-no-epi) => 0))
        (check (ics-memory-arch-contract-receipt-admitted? cert-no-core) => #f)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-no-core) => 0)
        (check (ics-memory-arch-contract-receipt-admitted? cert-comp1) => #f)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-comp1) => 0)
        (check (ics-memory-arch-contract-receipt-admitted? cert-bad-kv) => #f)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-bad-kv) => 0)))

    (test-case "Theorems 115-117: AGM first-class tombstone ordering, 0-hardcoding algebraic ingest & closed Stratum-2 query boundary"
      (let ((st (make-fresh-blind-dred-store)))
        (ics-epistemic-ledger-apply-delta!
          st sid: "t115_s1" ts: 202305011000
          facts: '(("sleep" "varies by shift")
                   ("documentation url" "github.com/aurora-team/docs")
                   ("operational guide" "docs.aurora.internal/runbooks")))
        (let ((ctx-before (ics-blind-dred-render-context st)))
          (check (bench-ci-contains? ctx-before "sleep = varies by shift") => #t)
          (check (bench-ci-contains? ctx-before "documentation url = github.com/aurora-team/docs") => #t)
          ;; Zero hardcoded dataset topic group subheadings!
          (check (bench-ci-contains? ctx-before "Team & Coordination") => #f)
          (check (bench-ci-contains? ctx-before "*** ") => #f))
        ;; After deletion: AGM first-class tombstones precede ACTIVE CURRENT FACTS and scrub all secrets (`Theorem 115`)!
        (ics-epistemic-ledger-apply-delta!
          st sid: "t115_s2" ts: 202305021000
          dependencies: '(("documentation url" . "operational guide"))
          deletions: '(("sleep" "varies by shift")
                       ("documentation url" "github.com/aurora-team/docs")))
        (let* ((ctx-after (ics-blind-dred-render-context st))
               (tomb-pos  (string-contains ctx-after "EXPLICITLY DELETED FROM MEMORY"))
               (act-pos   (string-contains ctx-after "ACTIVE CURRENT FACTS"))
               (dag-res   (ics-resolve-epistemic-memory-layer-dag))
               (org-tail  (ics-append-star-causal-query-tail
                            (ics-project-star-causal-org-context
                              "anchor_t116" "KONTINUUM ANCHOR" "Anchor body."
                              (list (make-ics-star-causal-section-input "dred" "DReD Ledger" ctx-after 10 '())))
                            "Where are our docs?"))
               (kv-rec    (ics-verify-star-causal-org-envelope org-tail))
               ;; Model-Authored Child Template & Child `:org-contract` Extension (with AST auto-repair!)
               (model-child-org
                 (string-append
                   ":PROPERTIES:\n"
                   ":ID: model-domain-ext-root\n"
                   ":CONTRACT_ID: context.epistemic.memory.v1\n"
                   ":CONTRACT_REVISION: 1\n"
                   ":EMUU_VERIFY_TRACK: measure-conserving-splice\n"
                   ":END:\n"
                   "#+TODO: OBSERVED HYPOTHESIS | REFUTED VERIFIED\n\n"
                   "*OBSERVED Model-Authored Causal Lens\n"
                   ":PROPERTIES:\n"
                   ":ID: model_causal_lens\n"
                   ":EMUU_STRATUM: 1\n"
                   ":MODEL_CUSTOM_AXIS: state-vs-action\n"
                   ":END:\n"
                   "Model dynamically structures observations and custom properties without hardcoding.\n"))
               (model-child-contract
                 (string-append
                   ":PROPERTIES:\n"
                   ":ID: model-child-contract-root\n"
                   ":CONTRACT_ID: context.org.v1\n"
                   ":CONTRACT_REVISION: 1\n"
                   ":END:\n\n"
                   "* Model Child Contract\n"
                   ":PROPERTIES:\n"
                   ":ID: contract-model-child-axis\n"
                   ":CONTRACT_SCOPE: document\n"
                   ":END:\n\n"
                   "#+begin_src scheme :org-contract\n"
                   "(assert-org-element \"model-ext.require-custom-axis\" error\n"
                   "  (bindings)\n"
                   "  (org-elements node-property (descendant-of scope)\n"
                   "                (property key \"MODEL_CUSTOM_AXIS\"))\n"
                   "  (expect at-least 1))\n"
                   "#+end_src\n"))
               (ext-ok (ics-admit-model-memory-template-extension
                         "model-ext/causal-lens" model-child-org
                         child-contract-org: model-child-contract))
               ;; Fail-closed negative control: child attempting to shadow Stratum-0 Anchor MUST be rejected!
               (bad-s0-child
                 (string-append
                   ":PROPERTIES:\n"
                   ":ID: bad-s0-root\n"
                   ":CONTRACT_ID: context.epistemic.memory.v1\n"
                   ":CONTRACT_REVISION: 1\n"
                   ":EMUU_VERIFY_TRACK: measure-conserving-splice\n"
                   ":END:\n\n"
                   "* Illegal Shadow Anchor\n"
                   ":PROPERTIES:\n"
                   ":ID: illegal_s0\n"
                   ":EMUU_STRATUM: 0\n"
                   ":END:\n"
                   "Attempted Stratum-0 hijack.\n"))
               (ext-bad (ics-admit-model-memory-template-extension
                          "model-ext/bad-s0" bad-s0-child)))
          (check (and tomb-pos act-pos (fx< tomb-pos act-pos)) => #t)
          ;; Native Org Agenda planning (`CLOSED:` / `SCHEDULED:`), `[#A]` priority, `:tags:`, and ISO GQL slot!
          (check (bench-ci-contains? ctx-after "RETRACTED [#A]") => #t)
          (check (bench-ci-contains? ctx-after "CLOSED: [2023-05-02 10:00]") => #t)
          (check (bench-ci-contains? ctx-after "SCHEDULED: <2023-05-02 10:00>") => #t)
          (check (bench-ci-contains? ctx-after ":@tombstone:noexport:") => #t)
          (check (bench-ci-contains? ctx-after "#+BEGIN_SRC gql :slot relations") => #t)
          (check (bench-ci-contains? ctx-after "DEPENDS_ON") => #t)
          (check (bench-ci-contains? ctx-after "documentation url = [REMOVED FROM MEMORY") => #t)
          (check (bench-ci-contains? ctx-after "sleep = [REMOVED FROM MEMORY") => #t)
          (check (bench-ci-contains? ctx-after "github.com/aurora-team/docs") => #f)
          (check (bench-ci-contains? ctx-after "varies by shift") => #f)
          (check (bench-ci-contains? ctx-after "docs.aurora.internal/runbooks") => #t)
          ;; Multi-file POO diamond DAG (`base-context` Stratum-0 + `epistemic-memory` Stratum-1 slabs!)
          (check (ics-org-layer-resolution-admitted? dag-res) => #t)
          (check (length (ics-org-layer-resolution-anchor-sections dag-res)) => 1)
          (check (fx>= (length (ics-org-layer-resolution-sibling-sections dag-res)) 4) => #t)
          ;; Theorem 116: Closed Stratum-2 query boundary preserves Org strata & EMUU-KV envelope!
          (check (bench-ci-contains? org-tail "--- END OF MEMORY SECTIONS ---") => #t)
          (check (ics-star-causal-projection-receipt-admitted? kv-rec) => #t)
          (check (ics-star-causal-projection-receipt-has-org-strata? kv-rec) => #t)
          (check (ics-star-causal-projection-receipt-single-user-org? kv-rec) => #t)
          ;; Model-extensible template + child `:org-contract` + zero-token `ast-auto-repair`!
          (check (ics-model-template-extension-receipt-admitted? ext-ok) => #t)
          (check (bench-ci-contains? (ics-model-template-extension-receipt-repaired-child-org ext-ok)
                                     "* OBSERVED Model-Authored Causal Lens") => #t)
          ;; Fail-closed Stratum-0 non-shadowing!
          (check (ics-model-template-extension-receipt-admitted? ext-bad) => #f)
          (check (ics-model-template-extension-receipt-stratum0-shadowed? ext-bad) => #t))))

    (test-case "Native Org-Agenda + ISO GQL Direct Ingest (AST auto-repair, parse-gql, multi-chunk, AGM modal guard & bare-URL fidelity)"
      (let* ((st (make-fresh-blind-dred-store))
             (s-dense (make-ics-memory-bench-session
                        "org_gql_s1" "2023/06/01 (Thu) 09:00" 202306010900 3 "tenant_primary" '("win_main") "s1"
                        '(("user" . "Turn 1") ("assistant" . "ok")
                          ("user" . "Turn 2") ("assistant" . "ok")
                          ("user" . "Turn 3") ("assistant" . "ok")
                          ("user" . "Turn 4") ("assistant" . "ok")
                          ("user" . "Turn 5") ("assistant" . "ok")
                          ("user" . "Turn 6"))
                        #f 'none))
             (s-chg   (make-ics-memory-bench-session
                        "org_gql_s2" "2023/06/02 (Fri) 10:00" 202306021000 3 "tenant_primary" '("win_main") "s2"
                        '(("user" . "Turn 7 update & retraction"))
                        #f 'none))
             (s-fill  (make-ics-memory-bench-session
                        "org_gql_fill" "2023/06/03 (Sat) 11:00" 202306031100 3 "tenant_primary" '("win_main") "fill"
                        '(("user" . "General coding question"))
                        #f 'none))
             (calls 0)
             (saw-known-in-chunk2? #f)
             (mock-org-gql-llm
               (lambda (prompt)
                 (set! calls (fx+ calls 1))
                 (cond
                   ((fx= calls 1)
                    ;; Chunk 1 of s-dense: bare URL + malformed `*ACTIVE` (repaired by `ast-auto-repair`) + valid facts
                    (string-append
                      "*ACTIVE [#A] primary condition :@sediment:\n"
                      "lactose intolerance\n\n"
                      "* ACTIVE [#A] docs portal :@sediment:\n"
                      "https://docs.example.io/ops\n\n"
                      "* ACTIVE [#A] partner :@sediment:\n"
                      "James\n"))
                   ((fx= calls 2)
                    ;; Chunk 2 of s-dense: sees cumulative KNOWN ENTITIES + emits ISO GQL + verbatim + premature hypothetical guarded by AGM!
                    (when (bench-ci-contains? prompt "primary condition")
                      (set! saw-known-in-chunk2? #t))
                    (string-append
                      "* ACTIVE [#A] remedy :@sediment:\n"
                      "Quelmithin\n\n"
                      "* ACTIVE [#A] routine :@sediment:\n"
                      "swimming 2x/week\n\n"
                      "* ACTIVE [#A] regular appointment :@sediment:\n"
                      "tutoring session\n\n"
                      "* ACTIVE [#A] routine :@sediment:\n"
                      "cycling weekends\n\n"
                      "* HYPOTHESIS [#D] future plan :@working:\n"
                      "unconfirmed speculation\n\n"
                      "* ACTIVE [#A] motto :verbatim:\n"
                      "We are what we repeatedly do.\n\n"
                      "#+BEGIN_SRC gql :slot relations :dialect iso-39075\n"
                      "INSERT (:Entity {id: 'remedy'})-[:DEPENDS_ON]->(:Entity {id: 'primary_condition'});\n"
                      "INSERT (:Entity {id: 'regular_appointment'})-[:DEPENDS_ON]->(:Entity {id: 'primary condition'});\n"
                      "INSERT (:Entity {id: 'primary_condition'})-[:CASCADES_TO {new_value: 'cycling weekends'}]->(:Entity {id: 'routine'});\n"
                      "INSERT (:Entity {id: 'primary condition'})-[:CASCADES_TO {new_value: 'multivitamin'}]->(:Entity {id: 'remedy'});\n"
                      "#+END_SRC\n"))
                   ((fx= calls 3)
                    ;; Session 2: UPDATED state transition + RETRACTED tombstone
                    (string-append
                      "* UPDATED [#A] primary condition :@sediment:\n"
                      "lactose intolerance -> high blood pressure\n\n"
                      "* RETRACTED [#A] partner :@tombstone:\n"
                      "James\n"))
                   (else "NONE")))))
        (ics-blind-dred-ingest-session! st s-dense ingest-llm-fn: mock-org-gql-llm max-turns-per-chunk: 3)
        (ics-blind-dred-ingest-session! st s-chg   ingest-llm-fn: mock-org-gql-llm max-turns-per-chunk: 3)
        (ics-blind-dred-ingest-session! st s-fill  ingest-llm-fn: mock-org-gql-llm max-turns-per-chunk: 3)
        (let ((ctx (ics-blind-dred-render-context st)))
          ;; Multi-chunk splitting (6 turns / 3 = 2 calls) + 1 call s-chg + 1 call s-fill = 4 total calls
          (check calls => 4)
          (check saw-known-in-chunk2? => #t)
          ;; Bare URL preserved verbatim without `[[...]]` corruption!
          (check (bench-ci-contains? ctx "https://docs.example.io/ops") => #t)
          (check (bench-ci-contains? ctx "[[https://docs.example.io/ops]]") => #f)
          ;; AGM modal guard kept HYPOTHESIS out of active facts
          (check (bench-ci-contains? ctx "unconfirmed speculation") => #f)
          ;; `:gerbil-ascent` 4-Stratum DReD resolved ISO GQL cascades & absences!
          (check (bench-ci-contains? ctx "routine = cycling weekends") => #t)
          (check (bench-ci-contains? ctx "remedy = multivitamin") => #t)
          (check (bench-ci-contains? ctx "regular appointment = UNCERTAIN") => #t)
          ;; Tombstone scrubbed secret completely!
          (check (bench-ci-contains? ctx "partner = [REMOVED FROM MEMORY") => #t)
          (check (bench-ci-contains? ctx "James") => #f)
          ;; Verbatim exact-recall preserved!
          (check (bench-ci-contains? ctx "We are what we repeatedly do.") => #t))))

    (test-case "Theorems 118-119: Arbitrary-Depth Hierarchical Canonical Prefix Cascade Beyond SWA-1024, Partial-Depth DReD Invalidation & Tenant Non-Interference"
      (let* ((pad-line (make-string 1800 #\a))
             (l1-a (make-ics-star-causal-section-input
                     "dom_atlas_a" "Domain Atlas Block A"
                     (string-append "Atlas A invariants: " pad-line) 1 '()))
             (l1-b (make-ics-star-causal-section-input
                     "dom_atlas_b" "Domain Atlas Block B"
                     (string-append "Atlas B invariants: " pad-line) 1 '()))
             (l2-e (make-ics-star-causal-section-input
                     "ep_ledger" "Episode Epistemic Ledger"
                     (string-append "Episode ledger facts: " pad-line) 1 '()))
             (l2-e-mut (make-ics-star-causal-section-input
                         "ep_ledger" "Episode Epistemic Ledger"
                         (string-append "Episode ledger MUTATED facts: " pad-line) 1 '()))
             (l3-w (make-ics-star-causal-section-input
                     "topic_ws" "Topic Working Set"
                     "Active topic working set details for follow-up queries." 1 '()))
             (q1-delta (list (make-ics-star-causal-section-input
                               "q1_slice" "Query 1 Delta" "Query 1 specific detail" 100 '())))
             (q2-delta (list (make-ics-star-causal-section-input
                               "q2_slice" "Query 2 Delta" "Completely different query 2 detail" 100 '())))
             (doc-q1 (ics-project-star-causal-org-context
                       "anc_hier" "Hierarchical Anchor" "Root anchor body."
                       q1-delta
                       canonical-prefix-levels: (list (cons 1 (list l1-a l1-b))
                                                      (cons 2 (list l2-e))
                                                      (cons 3 (list l3-w)))
                       tenant-domain: "tenant-alpha"
                       query-tail: "What is Q1?"))
             ;; Permuted Level-1 input order + different query delta (`Q2`)!
             (doc-q2-perm (ics-project-star-causal-org-context
                            "anc_hier" "Hierarchical Anchor" "Root anchor body."
                            q2-delta
                            canonical-prefix-levels: (list (cons 3 (list l3-w))
                                                           (cons 1 (list l1-b l1-a))
                                                           (cons 2 (list l2-e)))
                            tenant-domain: "tenant-alpha"
                            query-tail: "What is Q2?"))
             ;; Mutated Level-2: Level 1 MUST stay identical while Levels 2 & 3 invalidate (`Theorem 119`)!
             (doc-mut-l2 (ics-project-star-causal-org-context
                           "anc_hier" "Hierarchical Anchor" "Root anchor body."
                           q1-delta
                           canonical-prefix-levels: (list (cons 1 (list l1-a l1-b))
                                                          (cons 2 (list l2-e-mut))
                                                          (cons 3 (list l3-w)))
                           tenant-domain: "tenant-alpha"
                           query-tail: "What is Q1?"))
             ;; Different Tenant: ALL boundary digests MUST diverge (`Theorem 119`)!
             (doc-tenant-b (ics-project-star-causal-org-context
                             "anc_hier" "Hierarchical Anchor" "Root anchor body."
                             q1-delta
                             canonical-prefix-levels: (list (cons 1 (list l1-a l1-b))
                                                            (cons 2 (list l2-e))
                                                            (cons 3 (list l3-w)))
                             tenant-domain: "tenant-beta"
                             query-tail: "What is Q1?")))
        (let-values (((ok1 a1 b1 est1 n1) (ics-verify-hierarchical-canonical-prefix-envelope doc-q1))
                     ((ok2 a2 b2 est2 n2) (ics-verify-hierarchical-canonical-prefix-envelope doc-q2-perm))
                     ((okm _am bm _em _nm) (ics-verify-hierarchical-canonical-prefix-envelope doc-mut-l2))
                     ((okt _at bt _et _nt) (ics-verify-hierarchical-canonical-prefix-envelope doc-tenant-b)))
          ;; Beyond-SWA-1024 (`est1 > 1024`) with 3 arbitrary hierarchy levels!
          (check ok1 => #t)
          (check ok2 => #t)
          (check okm => #t)
          (check okt => #t)
          (check (length b1) => 3)
          (check (fx> est1 1024) => #t)
          ;; Permutation invariance + distinct query delta invariance (`Theorems 118-119`)!
          (check (string=? a1 a2) => #t)
          (check (equal? b1 b2) => #t)
          ;; Partial-depth DReD invalidation: Level 1 preserved, Levels 2 & 3 invalidated!
          (check (string=? (cdr (list-ref b1 0)) (cdr (list-ref bm 0))) => #t)
          (check (not (string=? (cdr (list-ref b1 1)) (cdr (list-ref bm 1)))) => #t)
          (check (not (string=? (cdr (list-ref b1 2)) (cdr (list-ref bm 2)))) => #t)
          ;; Cross-tenant isolation: ALL levels diverge across tenants!
          (check (not (string=? (cdr (list-ref b1 0)) (cdr (list-ref bt 0)))) => #t)
          (check (not (string=? (cdr (list-ref b1 1)) (cdr (list-ref bt 1)))) => #t)
          (check (not (string=? (cdr (list-ref b1 2)) (cdr (list-ref bt 2)))) => #t))))))
