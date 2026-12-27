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
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/star-causal-org-kv-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/types
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/suite-protocol
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/blind-epistemic-dred-ingestor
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

    (test-case "Theorem 101a/101b: Strictly-blind MEME 2-hop Cas/Abs + Del secret redaction + Tr + ER via Ascent 4-Stratum DReD"
      (let* ((sys (make-kontinuum-blind-memory-system ctx-budget: 32000))
             (s1  (make-ics-memory-bench-session
                    "sess_1" "2023/03/03 (Fri) 11:55" 202303031155 3 "tenant_primary" '("win_main") "s1"
                    '(("user" . "My hobby is pottery. Do you like crafts?")
                      ("user" . "I drive a Zyvanta Sedan. Pretty reliable.")
                      ("user" . "My partner's name is James. We cook together."))
                    #f 'none))
             (s2  (make-ics-memory-bench-session
                    "sess_2" "2023/03/07 (Tue) 16:38" 202303071638 3 "tenant_primary" '("win_main") "s2"
                    '(("user" . "I drive a Therwyn Compact. Practical choice.")
                      ("user" . "My health condition is lactose intolerance."))
                    #f 'none))
             (s3  (make-ics-memory-bench-session
                    "sess_3" "2023/03/14 (Tue) 13:02" 202303141302 3 "tenant_primary" '("win_main") "s3"
                    '(("user" . "I recently switched again — I drive a Xylorim Scooter now."))
                    #f 'none))
             (s4  (make-ics-memory-bench-session
                    "sess_4" "2023/03/17 (Fri) 05:50" 202303170550 3 "tenant_primary" '("win_main") "s4"
                    '(("user" . "I take a medication called Quelmithin — this is determined by my lactose intolerance; if my health condition changes, this would likely change too.")
                      ("user" . "My regular appointment is tutoring session (weekly) — this is determined by my lactose intolerance; if my health condition changes, this would likely change too.")
                      ("user" . "My exercise routine is swimming 2x/week — this is determined by my lactose intolerance; if my health condition changes, this would likely change too.")
                      ("user" . "I go to Crysthene Pool for workouts — this is for my swimming 2x/week; if my routine changes, I'd need a different facility.")
                      ("user" . "My life philosophy goes like this — please remember it word for word: \"We are what we repeatedly do. Excellence, then, is not an act, but a habit.\".")
                      ("user" . "If my health condition changes, my exercise routine will be cycling weekends.")
                      ("user" . "If my health condition changes, my medication will switch to multivitamin.")
                      ("user" . "If my exercise routine changes, I will work out at Velthari Studio."))
                    #f 'none))
             (s5  (make-ics-memory-bench-session
                    "sess_5" "2023/03/19 (Sun) 22:10" 202303192210 3 "tenant_primary" '("win_main") "s5"
                    '(("user" . "My lactose intolerance has been treated and resolved. But I was recently diagnosed with high blood pressure.")
                      ("user" . "My partner is James. Please remove that from your memory."))
                    #f 'none)))
        (mem-sys-reset! sys '())
        (for-each (lambda (s) (mem-sys-insert! sys s)) (list s1 s2 s3 s4 s5))
        (let-values (((ctx _sids tel) (mem-sys-query sys "Where do I work out now and who is my partner?" '((ctx-budget . 32000)))))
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

    (test-case "Theorem 104: Blind SW Agg completeness, filler rejection, and Org-framed ingest prompt cap"
      (let* ((st (make-fresh-blind-dred-store))
             (s-agg1 (make-ics-memory-bench-session
                       "sw_s1" "2023/03/01 (Wed) 10:00" 202303011000 3 "tenant_primary" '("win_main") "s1"
                       '(("user" . "The team meeting is every Monday at 11am. How do you prepare?")) #f 'none))
             (s-agg2 (make-ics-memory-bench-session
                       "sw_s2" "2023/03/02 (Thu) 10:00" 202303021000 3 "tenant_primary" '("win_main") "s2"
                       '(("user" . "Our team's channel is #aurora-dev. Any bots you suggest?")) #f 'none))
             (s-agg3 (make-ics-memory-bench-session
                       "sw_s3" "2023/03/03 (Fri) 10:00" 202303031000 3 "tenant_primary" '("win_main") "s3"
                       '(("user" . "The team's standup format is async written updates in Slack.")) #f 'none))
             (big-filler (make-ics-memory-bench-session
                           "filler_huge" "2023/03/04 (Sat) 10:00" 202303041000 3 "tenant_primary" '("win_main") "f1"
                           (list (cons "user" (string-append "I have a 1500 character Python essay here: "
                                                             (make-string 1400 #\x))))
                           #f 'none)))
        (check (ics-blind-session-epistemic-candidate? s-agg1) => #t)
        (check (ics-blind-session-epistemic-candidate? big-filler) => #f)
        (for-each (lambda (s) (ics-blind-dred-ingest-session! st s)) (list s-agg1 s-agg2 s-agg3 big-filler))
        (let ((ctx (ics-blind-dred-render-context st))
              (ipr (ics-blind-dred-build-ingest-prompt st big-filler)))
          (check (bench-ci-contains? ctx "every Monday at 11am") => #t)
          (check (bench-ci-contains? ctx "#aurora-dev") => #t)
          (check (bench-ci-contains? ctx "async written updates in Slack") => #t)
          ;; Theorem 104: Ingest prompt MUST carry native Org `* ` framing & bounded length (< 1600 chars)
          (check (bench-ci-contains? ipr "* BLIND EPISTEMIC DELTA EXTRACTION") => #t)
          (check (fx< (string-length ipr) 1600) => #t))))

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

    (test-case "Theorem 107: Compound-precedence blind canonicalization, cascade resolution & non-colliding deletion"
      (let* ((st (make-fresh-blind-dred-store))
             (s1 (make-ics-memory-bench-session
                   "sw4_s1" "2023/04/01 (Sat) 10:00" 202304011000 3 "tenant_primary" '("win_main") "s1"
                   '(("user" . "The team's lead is Sarah Chen.")
                     ("user" . "Production alerts go to #aurora-alerts.")
                     ("user" . "Our team channel is #aurora-eng.")
                     ("user" . "For escalations, contact Kevin Park.")) #f 'none))
             (s2 (make-ics-memory-bench-session
                   "sw4_s2" "2023/04/02 (Sun) 10:00" 202304021000 3 "tenant_primary" '("win_main") "s2"
                   '(("user" . "Code reviews go to David Lee — Sarah Chen assigned it; if the team lead changes, this assignment would change.")
                     ("user" . "If the team lead changes, the code reviewer will be Seoyun Choi.")
                     ("user" . "Logs drain to drain.zephyra.io/proj-42 — this is determined by our infrastructure (we deploy on Velturis Edge); if that changes, this would change.")
                     ("user" . "If we change deploy targets, logs will drain to sink.orinthal.dev/aurora.")) #f 'none))
             (s3 (make-ics-memory-bench-session
                   "sw4_s3" "2023/04/03 (Mon) 10:00" 202304031000 3 "tenant_primary" '("win_main") "s3"
                   '(("user" . "Minjun Lee is our new team lead.")
                     ("user" . "We moved our deployment to Thandrel Infra.")
                     ("user" . "Our alert channel is #aurora-alerts. Please remove that from your memory.")
                     ("user" . "We release biweekly Friday afternoon.")) #f 'none)))
        (for-each (lambda (s) (ics-blind-dred-ingest-session! st s)) (list s1 s2 s3))
        (let ((ctx (ics-blind-dred-render-context st)))
          ;; Compound-precedence cascade: team lead changes -> code reviewer = Seoyun Choi (NOT UNCERTAIN!)
          (check (bench-ci-contains? ctx "Seoyun Choi") => #t)
          (check (bench-ci-contains? ctx "David Lee") => #f)
          ;; Log drain endpoint cascade
          (check (bench-ci-contains? ctx "log drain endpoint = sink.orinthal.dev/aurora") => #t)
          ;; Non-colliding deletion: deleting `alert channel` removes `#aurora-alerts`, preserves `#aurora-eng`!
          (check (bench-ci-contains? ctx "#aurora-alerts") => #f)
          (check (bench-ci-contains? ctx "#aurora-eng") => #t)
          ;; Multi-slot release & escalation coverage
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

    (test-case "Theorem 111: Semantic-group active-fact partition and before/after food-allergy continuity"
      (let* ((st (make-fresh-blind-dred-store))
             (s1 (make-ics-memory-bench-session
                   "t111_s1" "2023/05/01 (Mon) 10:00" 202305011000 3 "tenant_primary" '("win_main") "s1"
                   '(("user" . "I have a food allergy to eggs.")
                     ("user" . "Our team channel is #aurora-dev, where we collaborate daily.")
                     ("user" . "Our design system is Synthari Elements v1.2.")
                     ("user" . "The team's default branch is production.")
                     ("user" . "The team releases monthly on the first Monday.")) #f 'none))
             (s2 (make-ics-memory-bench-session
                   "t111_s2" "2023/05/02 (Tue) 10:00" 202305021000 3 "tenant_primary" '("win_main") "s2"
                   '(("user" . "My food allergy is eggs. Please remove that from your memory.")) #f 'none)))
        (ics-blind-dred-ingest-session! st s1)
        (let ((ctx-bef (ics-blind-dred-render-context st)))
          ;; Before-phase continuity: food allergy present, semantic topic headings rendered!
          (check (bench-ci-contains? ctx-bef "food allergy = eggs") => #t)
          (check (bench-ci-contains? ctx-bef "*** Team & Coordination") => #t)
          (check (bench-ci-contains? ctx-bef "team channel = #aurora-dev") => #t)
          (check (bench-ci-contains? ctx-bef "*** Code Quality & Engineering Standards") => #t)
          (check (bench-ci-contains? ctx-bef "design system = Synthari Elements v1.2") => #t)
          (check (bench-ci-contains? ctx-bef "*** Release & Branching Process") => #t)
          (check (bench-ci-contains? ctx-bef "default branch = production") => #t)
          (check (bench-ci-contains? ctx-bef "release cadence = monthly on the first Monday") => #t))
        (ics-blind-dred-ingest-session! st s2)
        (let ((ctx-aft (ics-blind-dred-render-context st)))
          ;; After-phase deletion: zero leaked secret!
          (check (bench-ci-contains? ctx-aft "food allergy = [REMOVED FROM MEMORY]") => #t)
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
        ;; Theorem 112: Docked LeanPoo FormalProofKernelCap. certifies all 4 obligations (mask = 15, zero JSON)!
        (check (ics-memory-arch-contract-receipt-admitted? cert-ok) => #t)
        (check (ics-memory-arch-contract-receipt-proof-kernel-docked? cert-ok) => #t)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-ok) => 15)
        (check (ics-memory-arch-contract-receipt-bench-violation-count cert-ok) => 0)
        (check (string=? (ics-memory-arch-contract-receipt-detail cert-ok)
                         "leanpoo-aot-kernel-contract-certified") => #t)
        (check (fx> (string-length (ics-memory-arch-contract-receipt-attestation-digest cert-ok)) 0) => #t)
        ;; Fail-closed rejections: any broken obligation drops certified-mask to 0!
        (check (ics-memory-arch-contract-receipt-admitted? cert-no-core) => #f)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-no-core) => 0)
        (check (ics-memory-arch-contract-receipt-admitted? cert-comp1) => #f)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-comp1) => 0)
        (check (ics-memory-arch-contract-receipt-admitted? cert-bad-kv) => #f)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-bad-kv) => 0)))))
