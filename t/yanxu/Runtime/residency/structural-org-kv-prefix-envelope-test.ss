;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Uncached Structural EMUU-KV Envelope, Multi-Org-Turn Precedence,
;;; Adaptive Host-RAM SWA Anchor Cap, and Ordered Form-Field AST Test.

(import :std/test
        (only-in :std/string/misc string-contains)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-reader-template-org)
        :tao3k/kontinuum/runtime/inference-context/features/kv-hit-lattice/structural-kv-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-layer-envelope
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/star-causal-org-kv-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-atomic-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/interactive-gql-unfold-controller
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/abductive-multiwave-gql-controller)

(export structural-org-kv-prefix-envelope-test)

(def (%mk-wire (sys : :string) (usr : :string)) => :string
  (string-append "\x01;system\x02;" sys "\x01;user\x02;" usr))

(def structural-org-kv-prefix-envelope-test
  (test-suite "Structural EMUU-KV Multi-Org-Turn Envelope & Adaptive SWA Cap"

    (test-case "User Org-Fold memory turn takes precedence over Org system contract and yields cross-query identical canonical prefix"
      (let* ((st (make-fresh-unified-org-fold-store))
             (sys-a (epistemic-memory-reader-template-org))
             (sys-b (ics-interactive-unfold-system-prompt sys-a)))
        (ics-unified-org-fold-ingest-document! st
          (make-ics-org-fold-document "doc-db-v1" "Core DB Decision v1" 20260110 "2026-01-10"
            "tenant_primary" "engineering" '()
            (list (make-ics-org-fold-section "doc-db-v1" 0 "Initial Postgres" "db-rfc"
                    '("Initial ledger database uses PostgreSQL 16.") '() '() "v1")) 80))
        (ics-unified-org-fold-ingest-document! st
          (make-ics-org-fold-document "doc-db-v2" "Core DB Migration v2" 20260215 "2026-02-15"
            "tenant_primary" "engineering" '()
            (list (make-ics-org-fold-section "doc-db-v2" 0 "Migrate to TiDB" "db-rfc"
                    '("Updated ledger database to TiDB Serverless with RPO=0.") '("TiDB Serverless") '() "v2")) 80))
        ;; Test BOTH a zero-match multilingual query AND a matched English query appended via Org AST!
        (let-values (((ctx1 _d1 _m1) (ics-unified-org-fold-query st "我们核心账本数据库现在用的是什么？" ctx-budget: 3000 top-docs: 4 top-secs: 6))
                     ((ctx2 _d2 _m2) (ics-unified-org-fold-query st "What database did we migrate to and what is the RPO?" ctx-budget: 3000 top-docs: 4 top-secs: 6)))
          (let* ((u1 (ics-append-star-causal-query-tail ctx1 "我们核心账本数据库现在用的是什么？"))
                 (u2 (ics-append-star-causal-query-tail ctx2 "What database did we migrate to and what is the RPO?"))
                 (e1 (ics-build-structural-turn-envelope (%mk-wire sys-a u1)))
                 (e2 (ics-build-structural-turn-envelope (%mk-wire sys-a u2)))
                 (e3 (ics-build-structural-turn-envelope (%mk-wire sys-b u1)))
                 (b1 (ics-resolved-turn-envelope-canonical-prefix-boundaries e1))
                 (b2 (ics-resolved-turn-envelope-canonical-prefix-boundaries e2))
                 (b3 (ics-resolved-turn-envelope-canonical-prefix-boundaries e3)))
            ;; Both system and user turns contain :EMUU_STRATUM:, yet user turn MUST win!
            (check (ics-envelope-fast-has-org-strata? sys-a) => #t)
            (check (ics-resolved-turn-envelope-has-org-structure? e1) => #t)
            (check (ics-resolved-turn-envelope-has-org-c4-layers? e1) => #t)
            (check (ics-resolved-turn-envelope-single-user-org? e1) => #t)
            (check (pair? b1) => #t)
            (check (pair? b2) => #t)
            (check (pair? b3) => #t)
            ;; Two completely different queries (even 0-match vs matched!) on the SAME (system, corpus)
            ;; share 100% identical canonical prefix digest AND byte-identical prefix-wire!
            (check (caar b1) => 1)
            (check (cadar b1) => (cadar b2))
            (check (caddar b1) => (caddar b2))
            ;; Prefix-wire includes the full system prompt ahead of user Stratum-0/1!
            (check (and (string-contains (caddar b1) "epistemic_reader_anchor") #t) => #t)
            (check (and (string-contains (caddar b1) "anchor_unified_org_fold_memory") #t) => #t)
            ;; Changing the system prompt MUST change the Merkle-bound canonical prefix digest!
            (check (not (string=? (cadar b1) (cadar b3))) => #t)))))

    (test-case "System Org contract still resolves cleanly when user turn is plain text"
      (let* ((sys-a (epistemic-memory-reader-template-org))
             (e (ics-build-structural-turn-envelope (%mk-wire sys-a "Hello, summarize my notes."))))
        (check (ics-resolved-turn-envelope-has-org-structure? e) => #t)
        (check (ics-resolved-turn-envelope-single-user-org? e) => #f)))

    (test-case "Adaptive Host-RAM EMKV2 anchor cap admits 26B SWA checkpoints under 24GB macOS warn and fails closed at critical"
      (let ((cap-nom-16g  (structural-kv-adaptive-host-anchor-cap-bytes 16384 0))
            (cap-warn-2g3 (structural-kv-adaptive-host-anchor-cap-bytes 2330 1))
            (cap-warn-1g  (structural-kv-adaptive-host-anchor-cap-bytes 1024 1))
            (cap-crit-16g (structural-kv-adaptive-host-anchor-cap-bytes 16384 2))
            (swa-26b-b    (* 238 1024 1024)))
        (check (>= cap-nom-16g (* 2 swa-26b-b)) => #t)
        (check (<= cap-nom-16g +structural-kv-max-host-anchor-bytes+) => #t)
        (check (>= cap-warn-2g3 swa-26b-b) => #t)
        (check (<= cap-warn-1g (* 64 1024 1024)) => #t)
        (check cap-crit-16g => 0)))

    (test-case "Domain-agnostic AST inventory avoids duplicating combobox options into fields and leaks nothing on plain prose"
      (let* ((ast-lines
              '("textbox 'Title'"
                "textbox 'Body'"
                "StaticText 'Markdown allowed.'"
                "link 'Formatting help'"
                "combobox 'Forum'"
                "option 'pics'"
                "option 'news'"))
             (inv (ics-extract-structural-ast-inventory ast-lines))
             (flds (let ((p (assq 'fields inv))) (if p (cdr p) '())))
             (opts (let ((p (assq 'options inv))) (if p (cdr p) '())))
             (plain (ics-extract-structural-ast-inventory
                      '("用户：我们核心账本数据库迁移到 TiDB Serverless。"
                        "Engineer: Verified zero warnings across all modules."))))
        (check flds => '("Title" "Body"))
        (check (pair? opts) => #t)
        (check plain => '())))))
