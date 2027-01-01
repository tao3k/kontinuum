;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Submodule 36 Conformance & Anti-Hardcoding Test Suite (`Theorems 150-152`):
;;;   1. Theorem 150a: Bitemporal Root-Update Conservation (cross-timestamp INSERT
;;;      root mutation MUST materialize in `UPDATED ROOT ENTITY VALUES` & `#+RESULTS:`)
;;;      + Theorem 150b: Forward `AFFECTS` (Abs -> UNCERTAIN) vs `CASCADES_TO` (Cas)
;;;      disjointness + structural GQL DML glitch auto-repair (`MATCH (:Entity ...)`).
;;;   2. Theorem 151a-c: In-Corpus (`df > 0`) Shannon-IDF beam probes, Corpus-Wide
;;;      Closed-World Premise Soundness (zero false refutations when `df > 0`),
;;;      and Non-Vacuous Unfold Packing Liveness (oversized `SLICE` rows NEVER
;;;      silently dropped to `()`).
;;;   3. Theorem 152b: True `.org` Single-Source-of-Truth template loading +
;;;      Category-7 AST static verifier (`INLINE_ORG_TEMPLATE_STRING_APPEND`)
;;;      zero violations on `$LAB`'s `epistemic-memory-templates.ss` + `mask=63`.

(import :std/test
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-templates-root
                 reload-epistemic-memory-templates!
                 base-context-contract-org
                 epistemic-memory-ontology-org
                 epistemic-memory-ingest-template-org
                 epistemic-memory-unfold-template-org
                 epistemic-memory-reader-template-org)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/gql-ast-contract-validator
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-eval
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/unified-org-fold-memory
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/interactive-gql-unfold-controller
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/equivariance-ast-verifier
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/interface)

(export org-ssot-root-conservation-and-non-vacuous-unfold-test)

(def (%ci-has? (hay : :string) (needle : :string)) => :boolean
  (let* ((h (string-downcase hay)) (n (string-downcase needle))
         (hl (string-length h)) (nl (string-length n)))
    (if (fx= nl 0)
      #t
      (let lp ((i 0))
        (cond ((fx> (fx+ i nl) hl) #f)
              ((string=? (substring h i (fx+ i nl)) n) #t)
              (else (lp (fx+ i 1))))))))

(def org-ssot-root-conservation-and-non-vacuous-unfold-test
  (test-suite "Submodule 36: Org SSOT, Root Conservation, In-Corpus Probes & Non-Vacuous Unfold (Theorems 150-152)"
    (test-case "Theorem 150a-c: Root conservation + forward AFFECTS/CASCADES_TO + strict latent rule isolation"
      (let ((st (make-fresh-blind-dred-store))
            (doc1 (string-append
                    "#+NAME: mem_eval_delta\n"
                    "#+BEGIN_SRC gql\n"
                    "INSERT (:Entity {id: 'framework', value: 'synthari'});\n"
                    "INSERT (:Entity {id: 'build_tool', value: 'Zelthra Pack'});\n"
                    "INSERT (:Entity {id: 'project_structure', value: 'single-app'});\n"
                    "INSERT (:Entity {id: 'partner', value: 'James'});\n"
                    "INSERT (:Entity {id: 'framework'})-[:AFFECTS]->(:Entity {id: 'project_structure'});\n"
                    "INSERT (:Entity {id: 'framework'})-[:CASCADES_TO {new_value: 'Quorix Forge'}]->(:Entity {id: 'build_tool'});\n"
                    "#+END_SRC\n"))
            (doc2 (string-append
                    "#+NAME: mem_eval_delta\n"
                    "#+BEGIN_SRC gql\n"
                    "INSERT (:Entity {id: 'framework', value: 'Veltrion'});\n"
                    "MATCH (s:Entity {id: 'partner'}) DETACH DELETE s;\n"
                    "#+END_SRC\n")))
        (let-values (((_o1 d1 n1) (ics-blind-dred-eval-babel-document! st doc1 sid: "s1" ts: 202303150425)))
          (check (null? d1) => #t)
          (check (fx= n1 1) => #t)
          ;; Theorem 150c (BEFORE): Unactivated latent rule MUST NOT leak future value `Quorix Forge`!
          (let ((ctx-bef (ics-blind-dred-render-context st)))
            (check (%ci-has? ctx-bef "build tool = Zelthra Pack") => #t)
            (check (%ci-has? ctx-bef "Quorix Forge") => #f)
            (check (%ci-has? ctx-bef "project structure = single-app") => #t)))
        (let-values (((_o2 d2 n2) (ics-blind-dred-eval-babel-document! st doc2 sid: "s2" ts: 202303181254)))
          (check (null? d2) => #t)
          (check (fx= n2 1) => #t)
          (let ((ctx (ics-blind-dred-render-context st)))
            ;; Theorem 150a: Changed root `framework = Veltrion` MUST materialize in UPDATED!
            (check (%ci-has? ctx "UPDATED ROOT ENTITY VALUES") => #t)
            (check (%ci-has? ctx "framework = Veltrion") => #t)
            ;; Theorem 150b: `build tool` cascaded (`Quorix Forge`), `project structure` UNCERTAIN, `partner` RETRACTED!
            (check (%ci-has? ctx "build tool = Quorix Forge") => #t)
            (check (%ci-has? ctx "project structure = UNCERTAIN") => #t)
            (check (%ci-has? ctx "partner = [REMOVED FROM MEMORY") => #t)
            (check (%ci-has? ctx "James") => #f)))))

    (test-case "Theorem 152c: Clean ISO backslash-quote normalization + Tier-3 AST Self-Repair (ZERO typo bandages!)"
      ;; Backslash quote `\'PS Old Gen'.` must preserve exact single closing quote (NEVER double into `'PS Old Gen''.`)!
      (let-values (((r4 _n4) (ics-gql-deterministic-auto-repair
                               "INSERT (:Quote {id: 'log', text: 'pool \\'PS Old Gen\\'. done'});")))
        (let-values (((_lf _ld _lr _lc _ldel lq ds)
                      (ics-org-babel-parse-gql-dml-stmt r4 100 "s_err")))
          (check (null? ds) => #t)
          (check (pair? lq) => #t)
          (check (cadr (car lq)) => "pool 'PS Old Gen'. done")))
      ;; Broken header & missing colon MUST trigger Tier-3 LLM Self-Repair (not silently patched by typo tables!)
      (let* ((st (make-fresh-blind-dred-store))
             (calls 0)
             (mock-llm
              (lambda (_prompt)
                (set! calls (fx+ calls 1))
                (if (fx= calls 1)
                  "#+NAME: mem_eval_delta\n#+BEGIN_SRC_gql\nINSERT (:Entity {id 'db', value: 'Valkey'});\n#+END_SRC\n"
                  "#+NAME: mem_eval_delta\n#+BEGIN_SRC gql\nINSERT (:Entity {id: 'db', value: 'Valkey'});\n#+END_SRC\n")))
             (sess (make-ics-memory-bench-session
                     "s_tier3" "2026-01-01" 1000 1 "tenant_primary" '() "db"
                     '(("user" . "We use Valkey as our database.")) #f 'none)))
        (ics-blind-dred-ingest-session! st sess ingest-llm-fn: mock-llm)
        (check (fx= calls 2) => #t)
        (check (%ci-has? (ics-blind-dred-render-context st) "db = Valkey") => #t)))

    (test-case "Theorem 151a-c: In-corpus df>0 probes, corpus-wide CW soundness, non-vacuous unfold packing"
      (let ((st (make-fresh-lmev2-monoid-store)))
        (ics-lmev2-ingest-session!
          st
          (make-ics-memory-bench-session
            "traj_alpha" "2026-01-01" 1000 3 "tenant_primary" '("outcome_success") "Order laptop"
            (list (cons "trajectory_meta" "environment=workarena | outcome=success | goal=Order Dell XPS laptop")
                  (cons "step_0" "URL=https://sn.test/catalog | ACTION=click('Dell XPS') | THOUGHT=select laptop | AXTREE=RootWebArea 'Catalog'\nheading 'Dell XPS'\nradio '250 GB [subtract $300.00]'\nradio '500 GB [default]'"))
            #f 'none))
        ;; Query with MANY out-of-corpus df==0 words + 2 rare in-corpus words (`Dell`, `XPS`) + quoted existing term
        (let-values (((ctx tids _tel)
                      (ics-lmev2-query-context
                        st
                        "My boss asked me to rebalance and pinpoint the \"Dell XPS\" configuration with author:{author_name}!"
                        ctx-budget: 2600 swa-ring-slack: 760)))
          (check (member "traj_alpha" tids) => '("traj_alpha"))
          ;; Theorem 151b: Existing corpus atom `"Dell XPS"` + template `author:{author_name}` MUST NOT trigger premise-refuted!
          (check (%ci-has? ctx "VERDICT: premise-refuted") => #f))
        ;; Theorem 151b positive case: genuinely absent quoted control (`df == 0`) DOES trigger premise-refuted
        (let-values (((ctx-abs _tids2 _tel2)
                      (ics-lmev2-query-context
                        st
                        "Where is the \"QuantumHyperExportWidget\" button on Dell XPS?"
                        ctx-budget: 2600 swa-ring-slack: 760)))
          (check (%ci-has? ctx-abs "VERDICT: premise-refuted") => #t))
        ;; Theorem 151c: Oversized SLICE unfold row (> 600 BPE) into tight 180-BPE budget MUST NOT drop to ()!
        (let* ((big-val (string-append "url=https://sn.test/catalog ui=["
                                       (let lp ((k 0) (acc ""))
                                         (if (fx>= k 45) acc
                                             (lp (fx+ k 1) (string-append acc "radio 'Option " (number->string k) " [+$300.00]'; "))))
                                       "]"))
               (recs    (list (list "SLICE" "traj_alpha#0" big-val "workarena/success" "tenant_primary" "traj_alpha")))
               (base    "* Anchor\n:PROPERTIES:\n:ID: anc\n:EMUU_STRATUM: 0\n:END:\nBase.\n")
               (q-org   "#+NAME: unfold_step_1\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\nMATCH (n:Entity {id: 'traj_alpha#0'}) RETURN n;\n#+END_SRC\n"))
          (let-values (((_upd urec)
                        (ics-eval-gql-match-unfold-records-into-context
                          recs '() '() base q-org
                          block-name: "unfold_step_1" active-tenant: "tenant_primary" unfold-budget: 180)))
            (check (ics-dred-gql-unfold-context-receipt-prefix-conserved? urec) => #t)
            (check (ics-dred-gql-unfold-context-receipt-budget-respected? urec) => #t)
            (check (fx>= (length (ics-dred-gql-unfold-context-receipt-matched-rows urec)) 1) => #t)
            (check (fx> (ics-dred-gql-unfold-context-receipt-unfold-tokens urec) 0) => #t)))))

    (test-case "Theorem 152b: Org SSOT disk loading + Category-7 AST verifier (zero inline string-append templates)"
      (reload-epistemic-memory-templates!)
      (check (string? (epistemic-memory-templates-root)) => #t)
      (check (%ci-has? (base-context-contract-org) "contract.base-context.v1") => #t)
      (check (%ci-has? (epistemic-memory-ingest-template-org) "DEPENDS_ON") => #t)
      (check (%ci-has? (epistemic-memory-ontology-org) "AFFECTS") => #t)
      (check (%ci-has? (epistemic-memory-ingest-template-org) "CASCADES_TO") => #t)
      (check (%ci-has? (epistemic-memory-unfold-template-org) "MATCH (n:Entity") => #t)
      (check (%ci-has? (epistemic-memory-reader-template-org) "context.epistemic.memory.reader.v1") => #t)
      ;; Category-7 & 8 & 9 negative checks: catch inline Org templates, typo-bandage tables, & core modality leaks!
      (let ((bad-viols
              (ics-audit-scheme-sexpr-anti-hardcoding
                '(def +dup+ (string-append ":PROPERTIES:\n" "#+title: X\n" "#+BEGIN_SRC gql\n"))
                "synthetic-dup.ss"))
            (typo-viols
              (ics-audit-scheme-sexpr-anti-hardcoding
                '(%replace-substr s "{id '" "{id: '")
                "synthetic-typo.ss"))
            (mod-viols
              (ics-audit-scheme-sexpr-anti-hardcoding
                '(if has-lmev2-trajs? "AXTREE=" "ok")
                "runtime/inference-context/features/org-gql-context/synthetic.ss")))
        (check (pair? bad-viols) => #t)
        (check (pair? typo-viols) => #t)
        (check (pair? mod-viols) => #t))
      ;; Category-7/8/9 positive checks on real core files -> ZERO violations!
      (let* ((lab-file "/Users/guangtao/ghq/github.com/tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates.ss")
             (val-file "runtime/inference-context/features/org-gql-context/gql-ast-contract-validator.ss")
             (ev-file  "runtime/inference-context/features/org-gql-context/org-babel-gql-eval.ss")
             (led-file "runtime/inference-context/features/org-gql-context/epistemic-dred-ledger.ss")
             (lab-viols (if (file-exists? lab-file) (ics-audit-scheme-file-anti-hardcoding lab-file) '()))
             (val-viols (if (file-exists? val-file) (ics-audit-scheme-file-anti-hardcoding val-file) '()))
             (ev-viols  (if (file-exists? ev-file)  (ics-audit-scheme-file-anti-hardcoding ev-file)  '()))
             (led-viols (if (file-exists? led-file) (ics-audit-scheme-file-anti-hardcoding led-file) '())))
        (check (null? lab-viols) => #t)
        (check (null? val-viols) => #t)
        (check (null? ev-viols) => #t)
        (check (null? led-viols) => #t))
      ;; Full MemoryArchitectureContract bitmask (`mask=63`, `viols=0`)
      (dock-formal-proof-kernel-capability!)
      (let ((cert (ics-certify-memory-architecture-contract
                    bench-dir: "runtime/inference-context/features/memory-bench"
                    core-policy-delegated?: #t strictly-blind?: #t oopp-comp-1-count: 0)))
        (check (ics-memory-arch-contract-receipt-admitted? cert) => #t)
        (check (ics-memory-arch-contract-receipt-certified-mask cert) => 63)))

    (test-case "Decisions A & B: Unified L0/L1/L2 Org-Fold (Mixed Code+Chat+Trace), 1-Hop Rare-Atom Causal Discovery, Unclipped L2 Unfold & Core Purity"
      ;; 1. Verify unified core & memory system have ZERO benchmark forks / modality leaks / typo bandages!
      (check (null? (ics-audit-scheme-file-anti-hardcoding
                      "runtime/inference-context/features/org-gql-context/unified-org-fold-memory.ss")) => #t)
      (check (null? (ics-audit-scheme-file-anti-hardcoding
                      "runtime/inference-context/features/memory-bench/kontinuum-memory-system.ss")) => #t)
      ;; 2. Ingest mixed heterogeneous corpus into ONE unified `KontinuumOrgGqlMemorySystem.` (ZERO forks!):
      ;;    - Code file, Multilingual Chinese chat, Causal dependency + zero-overlap update, AND Web trace!
      (let ((sys (make-kontinuum-blind-memory-system ctx-budget: 5200 top-docs: 4 top-secs: 6)))
        (mem-sys-reset! sys '())
        (mem-sys-insert! sys
          (make-ics-memory-bench-session
            "code_kernel" "2026-01-01" 100 1 "tenant_primary" '("code") "allocator.ss"
            '(("file" . "(def (alloc-slab size) (if (> size 4096) 'huge 'small))")) #f 'none))
        (mem-sys-insert! sys
          (make-ics-memory-bench-session
            "chat_part2" "2026-01-02" 200 1 "tenant_primary" '("chat") "build setup"
            '(("user" . "Our build command is zelthra-build --prod, determined by our framework Synthari. If our framework changes, we switch to quorix-forge --prod.")) #f 'none))
        ;; Zero lexical overlap with `"build command"`, shares rare atom `Synthari`/`framework`!
        (mem-sys-insert! sys
          (make-ics-memory-bench-session
            "chat_change" "2026-01-05" 500 1 "tenant_primary" '("chat") "migration"
            '(("user" . "Update: we just migrated our framework off Synthari onto Veltrion today!")) #f 'none))
        (mem-sys-insert! sys
          (make-ics-memory-bench-session
            "trace_web" "2026-01-06" 600 2 "tenant_primary" '("outcome_success") "Order Dell XPS"
            (list (cons "trajectory_meta" "environment=workarena | outcome=success | goal=Configure Dell XPS SSD")
                  (cons "step_0" "URL=https://sn.test/catalog | ACTION=click('Dell XPS') | THOUGHT=open item | AXTREE=RootWebArea 'Catalog'\nradio '250 GB [subtract $300.00]'\nradio '500 GB [add $300.00]'"))
            #f 'none))
        ;; Query 1 (Theorem 153a: Direct seed `chat_part2` preserved AND 1-hop temporal update `chat_change` admitted!)
        (let-values (((ctx1 dids1 _tel1) (mem-sys-query sys "What is our build command now?" '((ctx-budget . 5200)))))
          (check (%ci-has? ctx1 "quorix-forge --prod") => #t)
          (check (%ci-has? ctx1 "Veltrion") => #t)
          (check (and (member "chat_part2" dids1) #t) => #t)
          (check (and (member "chat_change" dids1) #t) => #t))
        ;; Query 2 (Theorem 153b: WHERE n.id = '...' AST filter non-degeneracy — NEVER falls back to record #0!)
        (let-values (((ctx2 dids2 _tel2) (mem-sys-query sys "What is the price of the 500 GB SSD for Dell XPS?" '((ctx-budget . 5200)))))
          (check (and (member "trace_web" dids2) #t) => #t)
          (check (%ci-has? ctx2 "500 GB [add $300.00]") => #t)
          (check (or (%ci-has? ctx2 "L1 STRUCTURAL OUTLINES")
                     (%ci-has? ctx2 "CANONICAL L1 CORPUS OUTLINES")) => #t)
          (check (or (%ci-has? ctx2 "id='trace_web'")
                     (%ci-has? ctx2 ":ID: trace_web")) => #t)
          (let ((q-where "#+NAME: unfold_step_1\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\nMATCH (n:Entity) WHERE n.id = 'trace_web#0' RETURN n;\n#+END_SRC\n"))
            (let-values (((upd-ctx urec)
                          (ics-memory-system-unfold-gql
                            sys ctx2 q-where
                            block-name: "unfold_step_1"
                            active-tenant: "tenant_primary"
                            unfold-budget: 1600)))
              (check (ics-dred-gql-unfold-context-receipt-prefix-conserved? urec) => #t)
              (check (ics-dred-gql-unfold-context-receipt-budget-respected? urec) => #t)
              (check (ics-dred-gql-unfold-context-receipt-unfolded-entity-ids urec) => '("trace_web#0"))
              (check (%ci-has? upd-ctx "* DONE [#A] unfold_step_1") => #t)
              (check (%ci-has? upd-ctx ":unfold:") => #t)
              (check (%ci-has? upd-ctx "UNFOLD_COMPLETE") => #f)
              (check (%ci-has? upd-ctx "Eval Results:") => #f)
              (check (%ci-has? upd-ctx "500 GB [add $300.00]") => #t)))
          ;; Theorem 153b negative check: WHERE with nonexistent id MUST return 0 rows (NEVER unfiltered record #0!)
          (let ((q-miss "#+NAME: unfold_miss\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\nMATCH (n:Entity) WHERE n.id = 'nonexistent_999' RETURN n;\n#+END_SRC\n"))
            (let-values (((_u2 r2)
                          (ics-memory-system-unfold-gql
                            sys ctx2 q-miss block-name: "unfold_miss" active-tenant: "tenant_primary" unfold-budget: 800)))
              (check (null? (ics-dred-gql-unfold-context-receipt-unfolded-entity-ids r2)) => #t))))
        ;; Theorem 153c: Malformed Turn-1 `UNFOLD id='trace_web#0'` MUST trigger Tier-3 AST Self-Repair -> real unfold!
        (let* ((calls 0)
               (mock-llm
                (lambda (cur-ctx _q turn-idx)
                  (set! calls (fx+ calls 1))
                  (cond
                    ((fx= calls 1) "#+BEGIN_SRC gql\nUNFOLD id='trace_web#0'\n#+END_SRC")
                    ((fx= calls 2) "#+NAME: unfold_step_1\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\nMATCH (n:Entity {id: 'trace_web#0'}) RETURN n;\n#+END_SRC")
                    (else (if (%ci-has? cur-ctx "500 GB [add $300.00]") "\\boxed{$300.00}" "\\boxed{missing}"))))))
          (let-values (((ans lrec)
                        (ics-run-bounded-interactive-gql-unfold-loop
                          "* Anchor\n:PROPERTIES:\n:ID: anc\n:EMUU_STRATUM: 0\n:END:\nBase.\n"
                          "SSD price?"
                          mock-llm
                          (lambda (c g b)
                            (ics-memory-system-unfold-gql sys c g block-name: "unfold_step_1" unfold-budget: b))
                          unfold-budget: 800)))
            (check ans => "\\boxed{$300.00}")
            (check (fx= calls 3) => #t)
            (check (ics-interactive-unfold-loop-receipt-unfolded? lrec) => #t)
            (check (ics-interactive-unfold-loop-receipt-unfolded-entity-ids lrec) => '("trace_web#0"))))
        ;; UTF-8 multibyte unfold safety check (em-dash, arrows, currency symbols -> zero orgize span crash!)
        (let* ((utf8-base (string-append "* Anchor\n:PROPERTIES:\n:ID: anc\n:END:\nMenu — Option → €300 • item\n"))
               (utf8-rec  (list (list "L2_SECTION" "utf8_doc#0"
                                      "heading=step_0 | body=Status — Verified → 500 GB • add €300"
                                      "web" "tenant_primary" "utf8_doc")))
               (utf8-q    "#+NAME: unfold_utf8\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\nMATCH (n:Entity {id: 'utf8_doc#0'}) RETURN n;\n#+END_SRC\n"))
          (let-values (((upd-u r-u)
                        (ics-eval-gql-match-unfold-records-into-context
                          utf8-rec '() '() utf8-base utf8-q
                          block-name: "unfold_utf8" active-tenant: "tenant_primary" unfold-budget: 800)))
            (check (ics-dred-gql-unfold-context-receipt-prefix-conserved? r-u) => #t)
            (check (ics-dred-gql-unfold-context-receipt-unfolded-entity-ids r-u) => '("utf8_doc#0"))
            (check (%ci-has? upd-u "Verified") => #t)))))))
