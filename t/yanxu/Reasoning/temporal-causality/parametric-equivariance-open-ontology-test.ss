;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 8 Adversarial Metamorphic Equivariance, Open-Ontology `(ai-agentic-context +ontology)`,
;;; Model-Driven GQL `MATCH ... RETURN` Unfold, & 6-Bit LeanPoo Contract Admission Suite
;;; (`Theorems 135-137`).

(import :std/test
        :std/string/misc
        :clan/poo/object
        :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/interface
        :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/objects
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/open-ontology-gql-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-eval
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/equivariance-ast-verifier
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-architecture-contract)

(export parametric-equivariance-open-ontology-test)

(def (%has-sub? (hay : :string) (needle : :string)) => :boolean
  (let ((p (str-find-sub (string-downcase hay) (string-downcase needle))))
    (and (fixnum? p) (fx>= p 0))))

(def parametric-equivariance-open-ontology-test
  (test-suite "Theorems 135-137: Parametric Equivariance, (ai-agentic-context +ontology), GQL MATCH Unfold & 6-Bit Contract"

    (test-case "Theorem 136: (ai-agentic-context +ontology) Yuanxu POO Feature & open-world custom schema extension"
      (let* ((scoped ((.ref Feature 'refine) (.o)))
             (base   (ics-make-default-open-ontology-contract))
             (ext    (ics-gql-ontology-contract-extend
                       base
                       node-roles: '(("VerbatimLog" . quote))
                       edge-roles: '(("MIGRATES_TO" propagate forward)
                                     ("BLOCKED_BY"  invalidate reverse))
                       id-prop-keys: '("service")
                       val-prop-keys: '("region"))))
        ;; Feature contract verified via `(ai-agentic-context +ontology)`
        (check ((.ref (.ref Feature 'contract) '.element?) scoped) => #t)
        ;; Open-World node labels: ANY unknown label defaults to `'assert`, custom quote binds `'quote`
        (check (ics-ontology-resolve-node-role ext "Service") => 'assert)
        (check (ics-ontology-resolve-node-role ext "ClusterNode") => 'assert)
        (check (ics-ontology-resolve-node-role ext "VerbatimLog") => 'quote)
        ;; Custom edge roles bound monotonically without breaking base roles
        (let-values (((r1 d1) (ics-ontology-resolve-edge-role ext "MIGRATES_TO"))
                     ((r2 d2) (ics-ontology-resolve-edge-role ext "BLOCKED_BY"))
                     ((r3 d3) (ics-ontology-resolve-edge-role ext "CASCADES_TO")))
          (check r1 => 'propagate) (check d1 => 'forward)
          (check r2 => 'invalidate) (check d2 => 'reverse)
          (check r3 => 'propagate) (check d3 => 'forward))
        ;; Open positional property fallback works even on undeclared property keys
        (let-values (((eid val _q) (ics-ontology-resolve-node-props base '(("custom_k" . "svc_a") ("custom_v" . "eu_west")))))
          (check eid => "svc_a")
          (check val => "eu_west"))))

    (test-case "Theorem 135: Inline :org-ontology + Dynamic Metamorphic Equivariance across ZH, JA, & opaque symbols"
      (let ((eq-rec (ics-verify-bitemporal-equivariance-contract)))
        (check (ics-equivariance-audit-receipt-passed? eq-rec) => #t)
        (check (ics-equivariance-audit-receipt-equivariance-checked eq-rec) => 3)
        (check (ics-equivariance-audit-receipt-equivariance-failures eq-rec) => '())
        (check (ics-equivariance-audit-receipt-custom-ontology-ok? eq-rec) => #t)
        (check (ics-equivariance-audit-receipt-match-unfold-ok? eq-rec) => #t)))

    (test-case "Theorem 135b (Negative Attack): Native Scheme S-expr AST analyzer rejects hardcoded NL phrase tables & raw Org display"
      (let* ((bad-nl-form
              '(def (bad-classifier txt)
                 (or (bench-ci-contains? txt "just moved to a new city")
                     (bench-ci-contains? txt "switched to another provider")
                     (bench-ci-contains? txt "updated my home address"))))
             (bad-org-form
              '(def (bad-printer os)
                 (display "* ACTIVE Hardcoded Heading\n" os)))
             (clean-form
              '(def (clean-op k v)
                 (cons k v)))
             (v-nl    (ics-audit-scheme-sexpr-anti-hardcoding bad-nl-form "attack-nl.ss"))
             (v-org   (ics-audit-scheme-sexpr-anti-hardcoding bad-org-form "attack-org.ss"))
             (v-clean (ics-audit-scheme-sexpr-anti-hardcoding clean-form "clean.ss")))
        (check (pair? v-nl) => #t)
        (check (pair? v-org) => #t)
        (check (null? v-clean) => #t)))

    (test-case "Theorem 137a: Model-Driven GQL MATCH ... RETURN unfold isolates tombstones & foreign tenants and writes #+RESULTS: via orgize"
      (let* ((records '(("ACTIVE"    "primary_cluster" "Frankfurt"   "root-update"   "tenant_alpha")
                        ("CASCADED"  "alert_channel"   "#eu-ops"     "ascent-dred"   "tenant_alpha")
                        ("RETRACTED" "secret_token"    "TOK-9911"    "agm-tombstone" "tenant_alpha")
                        ("ACTIVE"    "primary_cluster" "ForeignLeak" "sediment"      "tenant_beta")))
             (tombs   '("secret_token"))
             (edges   '(("primary_cluster" . "alert_channel")))
             (query-org
              (string-append
                "#+NAME: unfold_cluster\n"
                "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                "MATCH (c:Cluster {id: 'primary_cluster'})-[:MIGRATES_TO]->(n) RETURN n;\n"
                "#+END_SRC\n")))
        (let-values (((out-org mrec)
                      (ics-org-babel-eval-gql-match-unfold
                        query-org records tombs edges
                        block-name: "unfold_cluster"
                        active-tenant: "tenant_alpha")))
          (check (ics-gql-match-unfold-receipt-foreign-tenant-denied mrec) => 1)
          (check (length (ics-gql-match-unfold-receipt-unfolded-entity-ids mrec)) => 2)
          (check (%has-sub? out-org "#+RESULTS: unfold_cluster") => #t)
          (check (%has-sub? out-org "#eu-ops") => #t)
          (check (%has-sub? out-org "ForeignLeak") => #f)
          (check (%has-sub? out-org "TOK-9911") => #f))))

    (test-case "Theorem 137b: 6-Bit LeanPoo Architecture Contract admits mask=63 and rejects when Bit 5 is missing"
      (dock-formal-proof-kernel-capability!)
      (let* ((bench-dir "runtime/inference-context/features/memory-bench")
             (cert-6bit (ics-certify-memory-architecture-contract
                          bench-dir: bench-dir
                          core-policy-delegated?: #t
                          strictly-blind?: #t
                          oopp-comp-1-count: 0
                          verify-equivariance?: #t))
             (cert-no-b5 (ics-certify-memory-architecture-contract
                           bench-dir: bench-dir
                           core-policy-delegated?: #t
                           strictly-blind?: #t
                           oopp-comp-1-count: 0
                           verify-equivariance?: #f)))
        (check (ics-memory-arch-contract-receipt-admitted? cert-6bit) => #t)
        (check (ics-memory-arch-contract-receipt-proof-kernel-docked? cert-6bit) => #t)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-6bit) => 63)
        (check (ics-memory-arch-contract-receipt-equivariance-verified? cert-6bit) => #t)
        ;; Missing Bit 5 MUST fail closed!
        (check (ics-memory-arch-contract-receipt-admitted? cert-no-b5) => #f)
        (check (ics-memory-arch-contract-receipt-certified-mask cert-no-b5) => 0)))))
