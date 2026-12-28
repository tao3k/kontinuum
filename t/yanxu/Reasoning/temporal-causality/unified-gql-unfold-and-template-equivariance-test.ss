;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Submodule 32 Offline Verification (`Theorems 138-140`):
;;;   1. `Theorem 138a`: EMUU-KV canonical Stratum-0/1 prefix byte-identity
;;;      conservation across single-round and multi-round AST-native Stratum-2
;;;      GQL `MATCH ... RETURN` unfolds (`ics-memory-system-unfold-gql`).
;;;   2. `Theorem 138b`: Bounded multi-tenant & AGM tombstone-safe GQL unfold
;;;      (`foreign-tenant-denied >= 1`, `tombstoned-filtered >= 1`,
;;;       `unfold-tokens <= unfold-budget`, zero secret leak in `#+RESULTS:`).
;;;   3. `Theorem 139`: Declarative `$LAB` gate template externalization &
;;;      POO model-extension (`extend-epistemic-memory-template-layer template-kind: 'gate`)
;;;      + bijective equivariance over custom multilingual gate templates.
;;;   4. `Theorem 140`: Expanded 7-file core S-expr AST anti-hardcoding closure
;;;      including negative test verifying `CORE_HARDCODED_PROMPT_LITERAL` catches
;;;      any attempt to hardcode LLM prompt prose back into core Scheme.

(import :std/test
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-gate-template-org
                 extend-epistemic-memory-template-layer)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/equivariance-ast-verifier
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/types
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/suite-protocol
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/kontinuum-memory-system)

(export unified-gql-unfold-and-template-equivariance-test)

(def (str-has? (hay : :string) (ndl : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length ndl)))
    (and (fx<= nl hl)
         (let lp ((i 0))
           (cond
             ((fx> (fx+ i nl) hl) #f)
             ((string=? (substring hay i (fx+ i nl)) ndl) #t)
             (else (lp (fx+ i 1))))))))

(def unified-gql-unfold-and-template-equivariance-test
  (test-suite "Submodule 32: Unified GQL Unfold, Declarative Gate & 7-File Core AST Closure (Theorems 138-140)"

    (test-case "Theorem 138a-b: EMUU-KV prefix-conserving, bounded, tenant- & tombstone-safe GQL MATCH unfold"
      (let* ((sys (make-kontinuum-blind-memory-system ctx-budget: 3600))
             (st-live (make-fresh-blind-dred-store))
             (doc1 (string-append
                     "#+BEGIN_SRC scheme :org-ontology\n"
                     "(ontology-edge-role \"MIGRATES_TO\" propagate forward)\n"
                     "(ontology-edge-role \"BLOCKED_BY\" invalidate reverse)\n"
                     "#+END_SRC\n"
                     "#+NAME: s1_init\n"
                     "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                     "INSERT (:Service {id: 'primary_region', value: 'Tokyo'});\n"
                     "INSERT (:Service {id: 'replica_region', value: 'Tokyo-Read-1'});\n"
                     "INSERT (:Service {id: 'secret_key', value: 'TOP-SECRET-999'});\n"
                     "INSERT (:Service {id: 'primary_region'})-[:MIGRATES_TO {new_value: 'Osaka-Read-2'}]->(:Service {id: 'replica_region'});\n"
                     "#+END_SRC\n"))
             (doc2 (string-append
                     "#+NAME: s2_upd\n"
                     "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                     "MATCH (n:Service {id: 'primary_region'}) SET n.value = 'Osaka';\n"
                     "MATCH (s:Service {id: 'secret_key'}) DETACH DELETE s;\n"
                     "#+END_SRC\n")))
        (ics-blind-dred-eval-babel-document! st-live doc1 ts: 100 sid: "s1")
        (ics-blind-dred-eval-babel-document! st-live doc2 ts: 200 sid: "s2")
        (let* ((base-ctx (ics-blind-dred-render-context st-live))
               (q-org    (string-append
                           "#+NAME: unfold_r1\n"
                           "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                           "MATCH (n:Service) RETURN n;\n"
                           "#+END_SRC\n"))
               (foreign  (list (list "ACTIVE" "foreign_srv" "FOREIGN-SECRET-777" "sediment" "tenant_beta"))))
          (let-values (((ctx1 rec1)
                        (ics-dred-eval-gql-match-unfold-into-context
                          st-live base-ctx q-org
                          block-name: "unfold_r1"
                          active-tenant: "tenant_alpha"
                          unfold-budget: 400
                          extra-records: foreign)))
            ;; Theorem 138a: byte-identical Stratum-0/1 prefix conservation
            (check (ics-dred-gql-unfold-context-receipt-prefix-conserved? rec1) => #t)
            (check (= (ics-dred-gql-unfold-context-receipt-prefix-hash-before rec1)
                      (ics-dred-gql-unfold-context-receipt-prefix-hash-after rec1)) => #t)
            ;; Theorem 138b: tenant & tombstone isolation + budget conservation
            (check (fx>= (ics-dred-gql-unfold-context-receipt-tombstoned-filtered rec1) 1) => #t)
            (check (fx>= (ics-dred-gql-unfold-context-receipt-foreign-tenant-denied rec1) 1) => #t)
            (check (ics-dred-gql-unfold-context-receipt-budget-respected? rec1) => #t)
            (check (str-has? ctx1 "Osaka-Read-2") => #t)
            (check (str-has? ctx1 "#+RESULTS: unfold_r1") => #t)
            (check (str-has? ctx1 "TOP-SECRET-999") => #f)
            (check (str-has? ctx1 "FOREIGN-SECRET-777") => #f)
            ;; Also verify unified `ics-memory-system-unfold-gql` bridge on `KontinuumOrgGqlMemorySystem.`
            (let-values (((sys-ctx sys-rec)
                          (ics-memory-system-unfold-gql
                            sys base-ctx q-org
                            block-name: "sys_unfold"
                            active-tenant: "tenant_alpha"
                            unfold-budget: 200
                            extra-records: foreign)))
              (check (ics-dred-gql-unfold-context-receipt-prefix-conserved? sys-rec) => #t)
              (check (str-has? sys-ctx "FOREIGN-SECRET-777") => #f))
            ;; Round 2 unfold preserves Round 1 prefix byte-identically too!
            (let-values (((ctx2 rec2)
                          (ics-dred-eval-gql-match-unfold-into-context
                            st-live ctx1 q-org
                            block-name: "unfold_r2"
                            active-tenant: "tenant_alpha"
                            unfold-budget: 18
                            extra-records: foreign)))
              (check (ics-dred-gql-unfold-context-receipt-prefix-conserved? rec2) => #t)
              (check (ics-dred-gql-unfold-context-receipt-budget-respected? rec2) => #t)
              (check (fx<= (ics-dred-gql-unfold-context-receipt-unfold-tokens rec2) 18) => #t)
              (check (str-has? ctx2 "TOP-SECRET-999") => #f))))))

    (test-case "Theorem 139: Declarative $LAB gate template externalization & POO extension"
      (let* ((base-tmpl (epistemic-memory-gate-template-org))
             (sess (make-ics-memory-bench-session
                     "s_zh" "2026-01-01" 202601010000 3 "tenant_alpha"
                     '("episodic") "zh-turn"
                     '(("user" . "\x6211;\x4eec;\x628a;\x6570;\x636e;\x5e93;\x8fc1;\x79fb;\x5230;\x5317;\x4eac;\x4e86;"))
                     #f 'none))
             (prompt-default (ics-blind-dred-build-gate-prompt sess))
             (custom-gate-org
              (string-append
                ":PROPERTIES:\n:ID: custom-gate-root\n:CONTRACT_ID: context.epistemic.memory.ingest.v1\n:CONTRACT_REVISION: 1\n:EMUU_VERIFY_TRACK: measure-conserving-splice\n:END:\n"
                "* Custom Gate Anchor\n"
                ":PROPERTIES:\n:ID: custom_gate_anchor\n:EMUU_STRATUM: 0\n:END:\n"
                "Custom localized gate template token_CUSTOM_99.\n"))
             (prompt-custom (ics-blind-dred-build-gate-prompt sess gate-template-org: custom-gate-org)))
        (check (str-has? base-tmpl "epistemic_gate_anchor") => #t)
        (check (str-has? prompt-default "epistemic_gate_anchor") => #t)
        (check (str-has? prompt-default "epistemic_gate_turns") => #t)
        (check (str-has? prompt-custom "token_CUSTOM_99") => #t)
        (check (str-has? prompt-custom "epistemic_gate_anchor") => #f)
        (let-values (((ok? _g _rep _adv _err)
                      (extend-epistemic-memory-template-layer
                        "model-ext/custom-gate" custom-gate-org template-kind: 'gate)))
          (check ok? => #t))))

    (test-case "Theorem 140: 7-module Core AST Closure + Negative Core Prompt Leak Detection"
      (let* ((bad-form
              '(make-org-section-spec
                 1 "Bad Core Gate"
                 body: "Does ANY user turn below state a concrete personal or project fact name habit schedule preference update dependency quote or deletion request? Reply ONLY YES or NO."))
             (bad-viols (ics-audit-scheme-sexpr-anti-hardcoding bad-form "synthetic-prompt-leak.ss"))
             (rec (ics-certify-memory-architecture-contract
                    bench-dir: "runtime/inference-context/features/memory-bench"
                    core-policy-delegated?: #t
                    strictly-blind?: #t
                    oopp-comp-1-count: 0
                    core-epistemic-owned?: #t
                    verify-equivariance?: #t)))
        (check (pair? bad-viols) => #t)
        (check (str-has? (car bad-viols) "CORE_HARDCODED_PROMPT_LITERAL") => #t)
        (check (ics-memory-arch-contract-receipt-admitted? rec) => #t)
        (check (ics-memory-arch-contract-receipt-certified-mask rec) => +memory-arch-full-obligation-mask+)
        (check (ics-memory-arch-contract-receipt-bench-violation-count rec) => 0)))))
