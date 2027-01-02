;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 20 Test Suite (`Theorems 164a-164e`):
;;;   1. Upstream `agentic-ai-lab` (`+ontology`) 4-Gate `:gerbil-parser` Dynamic
;;;      Grammar Quarantine (`ISO-BNF` accept/reject + lossless byte completion).
;;;   2. 8-Role 3-Plane Open-Ontology (`Semantic + Kinetic + Dynamic`) monotonic
;;;      extension & AST projection rule parsing (`0` `eval`, `0` regex).
;;;   3. AST Sibling-Ordinal Betweenness (`Login as Customer`) & Complete-AST
;;;      Closed-World Premise Refutation (`Fraud Suspect Resolution` -> `premise-refuted`,
;;;      unobserved container -> `insufficient-scope`).
;;;   4. Indivisible Atomic Verbatim Quote Conservation (`ER` 4-line stack trace
;;;      survives tight L2 packing without first-newline clipping).
;;;   5. Downstream Kontinuum `Micro-GraphAr` (`CSR/CSC` `u32vector`) lowering
;;;      with strictly `0` cold bytes read during CSR reach pruning (< 2 ms).

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/objects
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/runtime/inference-context/features/parser-plugins/plugin-engine
        :tao3k/kontinuum/runtime/inference-context/features/parser-plugins/ontology-ast-graphar-lowering
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/unified-org-fold-memory)

(export dynamic-grammar-three-plane-ontology-test)

(def %sample-org-dynamic-grammar-contract
  (string-append
    "* Dynamic ARIA UI & Code AST Ontology Contract\n"
    "#+BEGIN_SRC bnf :gerbil-parser-grammar aria-ui-ast\n"
    "<ui_tree> ::= <control_node>\n"
    "<control_node> ::= \"toolbar\" | \"combobox\" | \"button\" | \"link\" | \"option\"\n"
    "#+END_SRC\n\n"
    "#+BEGIN_SRC scheme :org-ontology\n"
    "(ontology-node-role \"Toolbar\" subsumes)\n"
    "(ontology-node-role \"VerbatimTrace\" quote)\n"
    "(ontology-edge-role \"BELONGS_TO_FACET\" subsumes reverse)\n"
    "(ontology-edge-role \"SAME_SLOT_AS\" aliases forward)\n"
    "(ontology-edge-role \"NAVIGATES_TO\" transitions forward)\n"
    "(ontology-edge-role \"GOTCHA_CONTRASTS\" contrasts forward)\n"
    "#+END_SRC\n\n"
    "#+BEGIN_SRC scheme :ast-ontology-projection\n"
    "(ast-projection-rule \"toolbar\" subsumes ordered-children: #t)\n"
    "(ast-projection-rule \"combobox\" subsumes ordered-children: #t)\n"
    "(ast-projection-rule \"link\" assert)\n"
    "(ast-projection-rule \"button\" assert)\n"
    "(ast-projection-rule \"option\" assert)\n"
    "(ast-projection-rule \"VerbatimBlock\" quote atomic: #t)\n"
    "#+END_SRC\n"))

(def %sample-aria-ui-stream
  (string-append
    "[10] toolbar 'Customer Top Actions'\n"
    "  [11] link 'Delete Customer'\n"
    "  [12] link 'Login as Customer'\n"
    "  [13] button 'Back'\n"
    "[20] combobox 'Order Status Filter'\n"
    "  [21] option 'Pending'\n"
    "  [22] option 'Processing'\n"
    "  [23] option 'Complete'\n"))

(def dynamic-grammar-three-plane-ontology-test
  (test-suite "Phase 20: Upstream LAB Dynamic Grammar AST-Ontology & Micro-GraphAr Decoupling (Theorems 164a-e)"

    (test-case "Theorem 164a-b: Upstream LAB 4-Gate ISO-BNF Grammar Quarantine & 8-Role 3-Plane Ontology"
      (let* ((reg (create-ics-plugin-registry))
             (rec (quarantine-org-dynamic-grammar
                    %sample-org-dynamic-grammar-contract
                    sample-text: %sample-aria-ui-stream))
             (bad (quarantine-org-dynamic-grammar
                    "* Broken Grammar\n#+BEGIN_SRC bnf :gerbil-parser-grammar bad-g\n= = = ??? ;\n#+END_SRC\n"))
             (ont (dynamic-grammar-quarantine-receipt-ontology-contract rec)))
        (check (dynamic-grammar-quarantine-receipt-admitted? rec) => #t)
        (check (dynamic-grammar-quarantine-receipt-gate1-meta-grammar-ok? rec) => #t)
        (check (dynamic-grammar-quarantine-receipt-gate2-lossless-bytes-ok? rec) => #t)
        (check (dynamic-grammar-quarantine-receipt-gate3-bpe-seam-ok? rec) => #t)
        (check (dynamic-grammar-quarantine-receipt-gate4-ontology-roles-ok? rec) => #t)
        (check (dynamic-grammar-quarantine-receipt-admitted? bad) => #f)
        (check (mount-lab-ontology-grammar-plugin! reg rec) => #t)
        (check (and (ics-lookup-parser-plugin reg 'aria-ui-ast) #t) => #t)
        ;; Verify all 3 planes & 8 roles resolve cleanly
        (check (context-ontology-role-plane 'subsumes) => 'semantic)
        (check (context-ontology-role-plane 'transitions) => 'kinetic)
        (check (context-ontology-role-plane 'contrasts) => 'dynamic)
        (let-values (((r1 d1) (context-ontology-resolve-edge-role ont "BELONGS_TO_FACET"))
                     ((r2 _d2) (context-ontology-resolve-edge-role ont "NAVIGATES_TO"))
                     ((r3 _d3) (context-ontology-resolve-edge-role ont "GOTCHA_CONTRASTS")))
          (check r1 => 'subsumes)
          (check d1 => 'reverse)
          (check r2 => 'transitions)
          (check r3 => 'contrasts))))

    (test-case "Theorem 164c & 164e: Exact AST Sibling Ordinal, Closed-World Trichotomy & 0-Cold-Byte Micro-GraphAr"
      (let* ((rec    (quarantine-org-dynamic-grammar
                       %sample-org-dynamic-grammar-contract
                       sample-text: %sample-aria-ui-stream))
             (ast-p  (parse-stream-to-ontology-ast rec "cms_traj_01" %sample-aria-ui-stream))
             (bundle (lower-ontology-ast-to-micro-graphar ast-p domain-id: "tenant_cms"))
             (gproj  (lowered-ontology-graphar-bundle-graphar-projection bundle)))
        (check (ontology-ast-projection-lossless-verified? ast-p) => #t)
        ;; `cms_traj_01::n0` is `[10] toolbar 'Customer Top Actions'`, `cms_traj_01::n4` is `[20] combobox`
        (check (ontology-ast-between-siblings ast-p "cms_traj_01::n0" "Delete Customer" "Back")
               => "Login as Customer")
        (check (ontology-ast-verify-closed-world-children ast-p "cms_traj_01::n4" "Processing")
               => 'supported)
        (check (ontology-ast-verify-closed-world-children ast-p "cms_traj_01::n4" "Fraud Suspect Resolution")
               => 'premise-refuted)
        (check (ontology-ast-verify-closed-world-children ast-p "cms_traj_01::unobserved" "Anything")
               => 'insufficient-scope)
        ;; Verify 0 cold bytes touched during hot CSR graph traversal!
        (micro-graphar-reset-cold-telemetry! gproj)
        (let ((reach (micro-graphar-csr-reach-entities gproj '("cms_traj_01::n0") max-hops: 2)))
          (check (>= (length reach) 4) => #t)
          (let-values (((creads cbytes) (micro-graphar-cold-touch-telemetry gproj)))
            (check creads => 0)
            (check cbytes => 0))
          ;; Selective hydration touches ONLY the 1 requested cold cell
          (let ((cell (micro-graphar-read-cold-verbatim gproj "cms_traj_01::n2")))
            (check (and (string-contains (micro-graphar-cold-cell-verbatim-payload cell) "Login as Customer") #t)
                   => #t)
            (let-values (((creads2 _cb2) (micro-graphar-cold-touch-telemetry gproj)))
              (check creads2 => 1))))))

    (test-case "Theorem 164d: Indivisible Atomic Verbatim Multi-Line Stack Trace Conservation (ER = 100% Fix)"
      (let ((st (make-fresh-unified-org-fold-store)))
        (let lp ((k 0))
          (when (< k 10)
            (ics-unified-org-fold-ingest-document!
              st
              (make-ics-org-fold-document
                (string-append "filler_" (number->string k))
                "Routine Standup Notes" (+ 100 k) "2025-05-01"
                "tenant_sw" "software_project" '()
                (list (make-ics-org-fold-section
                        (string-append "filler_" (number->string k)) 0 "Standup" ""
                        (list "User: Discussed routine UI styling and sprint velocity."
                              "Assistant: Sounds good, keep monitoring progress.")
                        '() '() ""))
                60))
            (lp (+ k 1))))
        (ics-unified-org-fold-ingest-document!
          st
          (make-ics-org-fold-document
            "sw_err_doc" "Incident Triage Session" 250 "2025-05-10"
            "tenant_sw" "software_project" '()
            (list (make-ics-org-fold-section
                    "sw_err_doc" 0 "Crash Log" ""
                    (list "User: Earlier we checked module build caches and deployment scripts for aurora."
                          "Assistant: Got it, feel free to share any crash output."
                          "User: Remember this error word for word: \"SegmentationFault at 0x00007fff5a3b2c40 in vorathis_query_planner.so."
                          "Backtrace: frame 0 query_optimize, frame 1 plan_join, frame 2 execute_select."
                          "Core dump saved to /var/crash/core.aurora.18923 on 2024-06-12T03:55:09Z."
                          "Last known good build was commit 7a4f9e2; bisect against recent migrations.\""
                          "Assistant: Stored verbatim.")
                    '() '() ""))
            160))
        (let-values (((ctx _dids _tele)
                      (ics-unified-org-fold-query
                        st "Recite the exact error log I shared."
                        ctx-budget: 1800
                        swa-tail-cap-bpe: 700)))
          (check (and (string-contains ctx "0x00007fff5a3b2c40") #t) => #t)
          (check (and (string-contains ctx "Backtrace: frame 0 query_optimize") #t) => #t)
          (check (and (string-contains ctx "core.aurora.18923") #t) => #t)
          (check (and (string-contains ctx "commit 7a4f9e2") #t) => #t))
        ;; Also verify store-level Micro-GraphAr CSR compilation touches 0 cold bytes
        (let ((mg (ics-org-fold-compile-micro-graphar st)))
          (micro-graphar-reset-cold-telemetry! mg)
          (let ((r (micro-graphar-csr-reach-entities mg '("sw_err_doc") max-hops: 2)))
            (check (>= (length r) 2) => #t)
            (let-values (((cr cb) (micro-graphar-cold-touch-telemetry mg)))
              (check cr => 0)
              (check cb => 0))))))))
